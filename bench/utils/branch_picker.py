"""Branch picker for every place bench talks to a git remote.

The branches are read live from the remote, so nothing is hardcoded except the
preferred default (press Enter). Set BENCH_BRANCH to skip the question.
"""

# imports - standard imports
import os
import sys
from functools import lru_cache

# imports - third party imports
import click

DEFAULT_BRANCH = "axeane_kompta"
BRANCH_ENV_VAR = "BENCH_BRANCH"


def is_interactive() -> bool:
	return sys.stdin.isatty() and sys.stdout.isatty()


@lru_cache(maxsize=None)
def list_branches(url: str) -> tuple[tuple[str, ...], str | None]:
	"""Returns (all branch names, the remote's default branch)."""
	from git.cmd import Git
	from git.exc import GitCommandError

	try:
		out = Git().ls_remote("--symref", url, "HEAD", "refs/heads/*")
	except GitCommandError as e:
		raise click.ClickException(f"Could not list the branches of {url}: {e.stderr.strip()}")

	branches, head = [], None
	for line in out.splitlines():
		value, _, ref = line.partition("\t")
		if value.startswith("ref: refs/heads/") and ref == "HEAD":
			head = value[len("ref: refs/heads/") :]
		elif ref.startswith("refs/heads/"):
			branches.append(ref[len("refs/heads/") :])

	if not branches:
		raise click.ClickException(f"No branches found on {url}")

	return tuple(sorted(branches)), head


def pick_branch(url: str, label: str, default: str | None = None) -> str:
	"""Lists every branch of `url` and asks which one to use.

	Enter takes `default`, else axeane_kompta, else the remote's default branch.
	Without a terminal the same default is used without asking.
	"""
	branches, head = list_branches(url)
	fallback = next(
		(b for b in (default, DEFAULT_BRANCH, head) if b in branches), branches[0]
	)

	forced = os.environ.get(BRANCH_ENV_VAR)
	if forced:
		if forced in branches:
			click.secho(f"{label}: using branch {forced} ({BRANCH_ENV_VAR})", fg="green")
			return forced
		click.secho(f"{label}: branch {forced} does not exist on this repo.", fg="yellow")

	if not is_interactive():
		click.secho(f"{label}: using branch {fallback}", fg="yellow")
		return fallback

	ordered = [fallback] + [b for b in branches if b != fallback]
	click.secho(f"\nBranches of {label}:", fg="cyan")
	for number, branch in enumerate(ordered, start=1):
		mark = "  (default)" if number == 1 else ""
		click.echo(f"  {number:>2}) {branch}{mark}")

	while True:
		answer = click.prompt(
			"Pick a number or name, Enter for default", default=fallback, show_default=True
		).strip()
		if answer in branches:
			return answer
		if answer.isdigit() and 1 <= int(answer) <= len(ordered):
			return ordered[int(answer) - 1]
		click.secho("Not in the list, try again.", fg="yellow")
