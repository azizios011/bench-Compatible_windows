# imports - standard imports
import atexit
import os
import stat
import tempfile

# imports - third party imports
import click

TOKEN_ENV_VAR = "BENCH_GH_TOKEN"
ASKPASS_ENV_VAR = "GIT_ASKPASS"

# bench subcommands that make git go over the network and therefore require
# a fresh, verified GitHub Fine-Grained PAT. One prompt per bench command
# invocation, regardless of how many apps that command touches internally.
GIT_TOUCHING_COMMANDS = {
	"init",
	"get",
	"get-app",
	"update",
	"switch-to-branch",
	"switch-to-develop",
}

# choice -> (label, prefix every token of that kind starts with)
TOKEN_KINDS = {
	"1": ("Fine-grained personal access token", "github_pat_"),
	"2": ("Classic personal access token", "ghp_"),
}
OTHER_PREFIXES = {
	"gho_": "OAuth access token",
	"ghu_": "GitHub App user token",
	"ghs_": "GitHub App installation token",
}

_askpass_script_path = None


def token_kind(token: str) -> str:
	for label, prefix in TOKEN_KINDS.values():
		if token.startswith(prefix):
			return label
	for prefix, label in OTHER_PREFIXES.items():
		if token.startswith(prefix):
			return label
	return "Unknown token type"


def _prompt_token() -> str:
	"""Asks which kind of token to use, then reads it and checks that it matches."""
	click.secho("\nWhich GitHub token do you want to use?", fg="cyan")
	for choice, (label, prefix) in TOKEN_KINDS.items():
		click.echo(f"  {choice}) {label}  ({prefix}...)")
	choice = click.prompt("Choice", type=click.Choice(list(TOKEN_KINDS)), default="1")
	label, prefix = TOKEN_KINDS[choice]

	while True:
		token = click.prompt(label, hide_input=True).strip()
		if token.startswith(prefix):
			return token
		click.secho(
			f"That is not a {label} (expected {prefix}..., got: {token_kind(token)}).",
			fg="yellow",
		)


def _inspect_token(token: str) -> dict:
	"""Checks the token against the GitHub API and returns what GitHub reports about it."""
	import requests

	try:
		resp = requests.get(
			"https://api.github.com/user",
			headers={
				"Authorization": f"Bearer {token}",
				"Accept": "application/vnd.github+json",
				"X-GitHub-Api-Version": "2022-11-28",
			},
			timeout=10,
		)
	except requests.RequestException as e:
		raise click.ClickException(f"Could not reach GitHub API to verify token: {e}")

	if resp.status_code != 200:
		raise click.ClickException(
			f"GitHub token rejected (HTTP {resp.status_code}). Check that it is valid, "
			"unexpired, and scoped to the repos you're about to touch."
		)

	user = resp.json()
	return {
		"type": token_kind(token),
		"owner": user.get("login", "unknown"),
		"name": user.get("name"),
		# only classic and OAuth tokens send this header
		"scopes": resp.headers.get("X-OAuth-Scopes"),
		"expires": resp.headers.get("github-authentication-token-expiration"),
	}


def _show_token_info(info: dict):
	if info["scopes"] is not None:
		permissions = info["scopes"] or "none (public read only)"
	else:
		permissions = "not reported by GitHub for this token type"

	owner = f"@{info['owner']}" + (f" ({info['name']})" if info["name"] else "")

	click.secho("\nGitHub token verified", fg="green")
	click.echo(f"  Type        : {info['type']}")
	click.echo(f"  Owner       : {owner}")
	click.echo(f"  Permissions : {permissions}")
	click.echo(f"  Expires     : {info['expires'] or 'no expiry reported'}")
	click.echo("  Token name and creation date: see https://github.com/settings/tokens")
	click.echo("  (GitHub's API does not give them out)\n")


def _write_askpass_script() -> str:
	"""
	Writes a throwaway helper git can call for credentials. It reads the token from
	the environment at call time, so the token itself is never written to disk.
	"""
	fd, path = tempfile.mkstemp(prefix="bench-askpass-", suffix=".py")
	with os.fdopen(fd, "w") as f:
		f.write(
			"#!/usr/bin/env python3\n"
			"import os, sys\n"
			f"token = os.environ.get({TOKEN_ENV_VAR!r}, '')\n"
			"prompt = sys.argv[1] if len(sys.argv) > 1 else ''\n"
			"print('x-access-token' if 'Username' in prompt else token)\n"
		)
	os.chmod(path, stat.S_IRWXU)  # 0700, owner-only
	return path


def _cleanup_askpass_script():
	global _askpass_script_path
	if _askpass_script_path and os.path.exists(_askpass_script_path):
		try:
			os.remove(_askpass_script_path)
		except OSError:
			pass
	_askpass_script_path = None


def ensure_github_token(command: str):
	"""
	Gate for git-touching bench commands. Lets you pick the token kind, prompts
	for it (and live-validates it) before the command is allowed to proceed,
	then wires up an ephemeral GIT_ASKPASS helper so every git clone/pull/fetch
	spawned during this command authenticates with it.
	"""
	global _askpass_script_path

	if command not in GIT_TOUCHING_COMMANDS:
		return

	token = os.environ.get(TOKEN_ENV_VAR)
	if not token:
		click.secho(f"`bench {command}` needs a GitHub token.", fg="yellow")
		token = _prompt_token()

	_show_token_info(_inspect_token(token))

	os.environ[TOKEN_ENV_VAR] = token
	os.environ["GIT_TERMINAL_PROMPT"] = "0"

	_askpass_script_path = _write_askpass_script()
	os.environ[ASKPASS_ENV_VAR] = _askpass_script_path
	atexit.register(_cleanup_askpass_script)
