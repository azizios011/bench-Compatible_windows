# imports - third party imports
import click


@click.command("init", help="Initialize a new bench instance in the specified path")
@click.argument("path")
@click.option(
	"--version",
	"--frappe-branch",
	"frappe_branch",
	default=None,
	help="Clone a particular branch of frappe",
)
@click.option(
	"--ignore-exist", is_flag=True, default=False, help="Ignore if Bench instance exists."
)
@click.option(
	"--python", type=str, default="python3", help="Path to Python Executable."
)
@click.option(
	"--apps_path", default=None, help="path to json files with apps to install after init"
)
@click.option("--frappe-path", default=None, help="path to frappe repo")
@click.option(
	"--erpnext",
	"erpnext_path",
	is_flag=False,
	flag_value="",
	help="Use erpnext. Bare flag clones the default fork; pass a URL/path to override it.",
)
@click.option(
	"--print-designer",
	"print_designer_path",
	is_flag=False,
	flag_value="",
	help="Use print_designer. Bare flag clones the default fork; pass a URL/path to override it.",
)
@click.option(
	"--hrms",
	"hrms_path",
	is_flag=False,
	flag_value="",
	help="Use hrms. Bare flag clones the default fork; pass a URL/path to override it.",
)
@click.option(
	"--payments",
	"payments_path",
	is_flag=False,
	flag_value="",
	help="Use payments. Bare flag clones the default fork; pass a URL/path to override it.",
)
@click.option(
	"--webshop",
	"webshop_path",
	is_flag=False,
	flag_value="",
	help="Use webshop. Bare flag clones the default fork; pass a URL/path to override it.",
)
@click.option(
	"--builder",
	"builder_path",
	is_flag=False,
	flag_value="",
	help="Use builder. Bare flag clones the default fork; pass a URL/path to override it.",
)
@click.option(
	"--crm",
	"crm_path",
	is_flag=False,
	flag_value="",
	help="Use crm. Bare flag clones the default fork; pass a URL/path to override it.",
)
@click.option(
	"--drive",
	"drive_path",
	is_flag=False,
	flag_value="",
	help="Use drive. Bare flag clones the default fork; pass a URL/path to override it.",
)
@click.option(
	"--books",
	"books_path",
	is_flag=False,
	flag_value="",
	help="Use books. Bare flag clones the default fork; pass a URL/path to override it.",
)
@click.option(
	"--pilot",
	"pilot_path",
	is_flag=False,
	flag_value="",
	help="Use pilot (opt-in only, never cloned by default). Bare flag clones the default fork; pass a URL/path to override it.",
)
@click.option("--erpnext-branch", default=None, help="Clone a particular branch of erpnext")
@click.option("--print-designer-branch", default=None, help="Clone a particular branch of print_designer")
@click.option("--hrms-branch", default=None, help="Clone a particular branch of hrms")
@click.option("--payments-branch", default=None, help="Clone a particular branch of payments")
@click.option("--webshop-branch", default=None, help="Clone a particular branch of webshop")
@click.option("--builder-branch", default=None, help="Clone a particular branch of builder")
@click.option("--crm-branch", default=None, help="Clone a particular branch of crm")
@click.option("--drive-branch", default=None, help="Clone a particular branch of drive")
@click.option("--books-branch", default=None, help="Clone a particular branch of books")
@click.option("--pilot-branch", default=None, help="Clone a particular branch of pilot")
@click.option("--skip-frappe-clone", is_flag=True, default=False, help="Skip frappe clone if app exists")
@click.option("--skip-erpnext-clone", is_flag=True, default=False, help="Skip erpnext clone if app exists")
@click.option("--skip-print-designer-clone", is_flag=True, default=False, help="Skip print_designer clone if app exists")
@click.option("--skip-hrms-clone", is_flag=True, default=False, help="Skip hrms clone if app exists")
@click.option("--skip-payments-clone", is_flag=True, default=False, help="Skip payments clone if app exists")
@click.option("--skip-webshop-clone", is_flag=True, default=False, help="Skip webshop clone if app exists")
@click.option("--skip-builder-clone", is_flag=True, default=False, help="Skip builder clone if app exists")
@click.option("--skip-crm-clone", is_flag=True, default=False, help="Skip crm clone if app exists")
@click.option("--skip-drive-clone", is_flag=True, default=False, help="Skip drive clone if app exists")
@click.option("--skip-books-clone", is_flag=True, default=False, help="Skip books clone if app exists")
@click.option("--skip-pilot-clone", is_flag=True, default=False, help="Skip pilot clone if app exists")
@click.option("--clone-from", default=None, help="copy repos from path")
@click.option(
	"--clone-without-update", is_flag=True, help="copy repos from path without update"
)
@click.option("--no-procfile", is_flag=True, help="Do not create a Procfile")
@click.option(
	"--no-backups",
	is_flag=True,
	help="Do not set up automatic periodic backups for all sites on this bench",
)
@click.option(
	"--skip-redis-config-generation",
	is_flag=True,
	help="Skip redis config generation if already specifying the common-site-config file",
)
@click.option("--skip-assets", is_flag=True, default=False, help="Do not build assets")
@click.option("--install-app", help="Install particular app after initialization")
@click.option("--verbose", is_flag=True, help="Verbose output during install")
@click.option(
	"--dev",
	is_flag=True,
	default=False,
	help="Enable developer mode and install development dependencies.",
)
@click.option(
	"--rollback/--no-rollback",
	default=None,
	help="Remove the bench directory if initialization fails. Asks if not set.",
)
def init(
	path,
	apps_path,
	frappe_path,
	erpnext_path,
	print_designer_path,
	hrms_path,
	payments_path,
	webshop_path,
	builder_path,
	crm_path,
	drive_path,
	books_path,
	pilot_path,
	frappe_branch,
	erpnext_branch,
	print_designer_branch,
	hrms_branch,
	payments_branch,
	webshop_branch,
	builder_branch,
	crm_branch,
	drive_branch,
	books_branch,
	pilot_branch,
	skip_frappe_clone,
	skip_erpnext_clone,
	skip_print_designer_clone,
	skip_hrms_clone,
	skip_payments_clone,
	skip_webshop_clone,
	skip_builder_clone,
	skip_crm_clone,
	skip_drive_clone,
	skip_books_clone,
	skip_pilot_clone,
	no_procfile,
	no_backups,
	clone_from,
	verbose,
	skip_redis_config_generation,
	clone_without_update,
	ignore_exist=False,
	skip_assets=False,
	python="python3",
	install_app=None,
	dev=False,
	rollback=None,
):
	import os

	from bench.utils import log
	from bench.utils.system import init

	if not ignore_exist and os.path.exists(path):
		log(f"Bench instance already exists at {path}", level=2)
		return

	try:
		init(
			path,
			apps_path=apps_path,  # can be used from --config flag? Maybe config file could have more info?
			no_procfile=no_procfile,
			no_backups=no_backups,
			frappe_path=frappe_path,
			erpnext_path=erpnext_path,
			print_designer_path=print_designer_path,
			hrms_path=hrms_path,
			payments_path=payments_path,
			webshop_path=webshop_path,
			builder_path=builder_path,
			crm_path=crm_path,
			drive_path=drive_path,
			books_path=books_path,
			pilot_path=pilot_path,
			frappe_branch=frappe_branch,
			erpnext_branch=erpnext_branch,
			print_designer_branch=print_designer_branch,
			hrms_branch=hrms_branch,
			payments_branch=payments_branch,
			webshop_branch=webshop_branch,
			builder_branch=builder_branch,
			crm_branch=crm_branch,
			drive_branch=drive_branch,
			books_branch=books_branch,
			pilot_branch=pilot_branch,
			skip_frappe_clone=skip_frappe_clone,
			skip_erpnext_clone=skip_erpnext_clone,
			skip_print_designer_clone=skip_print_designer_clone,
			skip_hrms_clone=skip_hrms_clone,
			skip_payments_clone=skip_payments_clone,
			skip_webshop_clone=skip_webshop_clone,
			skip_builder_clone=skip_builder_clone,
			skip_crm_clone=skip_crm_clone,
			skip_drive_clone=skip_drive_clone,
			skip_books_clone=skip_books_clone,
			skip_pilot_clone=skip_pilot_clone,
			install_app=install_app,
			clone_from=clone_from,
			skip_redis_config_generation=skip_redis_config_generation,
			clone_without_update=clone_without_update,
			skip_assets=skip_assets,
			python=python,
			verbose=verbose,
			dev=dev,
		)
		log(f"Bench {path} initialized", level=1)
	except SystemExit:
		raise
	except Exception:
		import shutil
		import time

		from bench.utils import get_traceback

		# add a sleep here so that the traceback of other processes doesnt overlap with the prompts
		time.sleep(1)
		print(get_traceback())

		log(f"There was a problem while creating {path}", level=2)
		if rollback is None:
			rollback = click.confirm("Do you want to rollback these changes?")

		if not rollback:
			raise click.Abort()

		log(f'Rolling back Bench "{path}"')
		if os.path.exists(path):
			shutil.rmtree(path)


@click.command("drop")
@click.argument("path")
def drop(path):
	from bench.bench import Bench
	from bench.exceptions import BenchNotFoundError, ValidationError

	bench = Bench(path)

	if not bench.exists:
		raise BenchNotFoundError(f"Bench {bench.name} does not exist")

	if bench.sites:
		raise ValidationError("Cannot remove non-empty bench directory")

	bench.drop()

	print("Bench dropped")


@click.command(
	["get", "get-app"],
	help="Clone an app from the internet or filesystem and set it up in your bench",
)
@click.argument("name", nargs=-1)  # Dummy argument for backward compatibility
@click.argument("git-url")
@click.option("--branch", default=None, help="branch to checkout")
@click.option(
	"--overwrite",
	is_flag=True,
	default=False,
	help="Overwrite and reinstall apps that already exist, without a prompt",
)
@click.option("--skip-assets", is_flag=True, default=False, help="Do not build assets")
@click.option(
	"--soft-link",
	is_flag=True,
	default=False,
	help="Create a soft link to git repo instead of clone.",
)
@click.option(
	"--init-bench", is_flag=True, default=False, help="Initialize Bench if not in one"
)
@click.option(
	"--resolve-deps",
	is_flag=True,
	default=False,
	help="Resolve dependencies before installing app",
)
@click.option(
	"--cache-key",
	type=str,
	default=None,
	help="Caches get-app artifacts if provided (only first 10 chars is used)",
)
@click.option(
	"--compress-artifacts",
	is_flag=True,
	default=False,
	help="Whether to gzip get-app artifacts that are to be cached",
)
def get_app(
	git_url,
	branch,
	name=None,
	overwrite=False,
	skip_assets=False,
	soft_link=False,
	init_bench=False,
	resolve_deps=False,
	cache_key=None,
	compress_artifacts=False,
):
	"clone an app from the internet and set it up in your bench"
	from bench.app import get_app

	get_app(
		git_url,
		branch=branch,
		skip_assets=skip_assets,
		overwrite=overwrite,
		soft_link=soft_link,
		init_bench=init_bench,
		resolve_deps=resolve_deps,
		cache_key=cache_key,
		compress_artifacts=compress_artifacts,
	)


@click.command("new-app", help="Create a new Frappe application under apps folder")
@click.option(
	"--no-git",
	is_flag=True,
	flag_value="--no-git",
	help="Do not initialize git repository for the app (available in Frappe v14+)",
)
@click.argument("app-name")
def new_app(app_name, no_git=None):
	from bench.app import new_app

	new_app(app_name, no_git)


@click.command(
	["remove", "rm", "remove-app"],
	help=(
		"Completely remove app from bench and re-build assets if not installed on any site"
	),
)
@click.option("--no-backup", is_flag=True, help="Do not backup app before removing")
@click.option("--force", is_flag=True, help="Force remove app")
@click.argument("app-name")
def remove_app(app_name, no_backup=False, force=False):
	from bench.bench import Bench

	bench = Bench(".")
	bench.uninstall(app_name, no_backup=no_backup, force=force)


@click.command("exclude-app", help="Exclude app from updating")
@click.argument("app_name")
def exclude_app_for_update(app_name):
	from bench.app import add_to_excluded_apps_txt

	add_to_excluded_apps_txt(app_name)


@click.command("include-app", help="Include app for updating")
@click.argument("app_name")
def include_app_for_update(app_name):
	"Include app from updating"
	from bench.app import remove_from_excluded_apps_txt

	remove_from_excluded_apps_txt(app_name)


@click.command(
	"pip",
	context_settings={"ignore_unknown_options": True, "help_option_names": []},
	help="For pip help use `bench pip help [COMMAND]` or `bench pip [COMMAND] -h`",
)
@click.argument("args", nargs=-1)
@click.pass_context
def pip(ctx, args):
	"Run pip commands in bench env"
	import os
	import shutil

	from bench.utils import use_uv
	from bench.utils.bench import get_env_cmd

	if "--break-system-packages" not in args:
		args = args + ("--break-system-packages",)

	env_py = get_env_cmd("python")
	if use_uv() and (env_uv := shutil.which("uv")):
		os.execv(env_uv, (env_uv, "pip") + args + ("--python", env_py))
	else:
		os.execv(env_py, (env_py, "-m", "pip") + args)


@click.command(
	"validate-dependencies",
	help="Validates that all requirements specified in frappe-dependencies are met curently.",
)
@click.pass_context
def validate_dependencies(ctx):
	"Validate all specified frappe-dependencies."
	from bench.bench import Bench
	from bench.app import App

	bench = Bench(".")

	for app_name in bench.apps:
		app = App(app_name, bench=bench)
		app.validate_app_dependencies(throw=True)
