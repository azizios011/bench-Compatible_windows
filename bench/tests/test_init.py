# imports - standard imports
import json
import os
import shutil
import subprocess
import unittest
from tempfile import TemporaryDirectory
from unittest.mock import MagicMock, patch

# imports - third paty imports
import git

# imports - module imports
from bench.utils import exec_cmd
from bench.app import App
from bench.tests.test_base import FRAPPE_BRANCH, TestBenchBase
from bench.bench import Bench


# changed from frappe_theme because it wasn't maintained and incompatible,
# chat app & wiki was breaking too. hopefully frappe_docs will be maintained
# for longer since docs.erpnext.com is powered by it ;)
TEST_FRAPPE_APP = "frappe_docs"


class TestBenchInit(TestBenchBase):
	@patch("bench.bench.use_uv", return_value=True)
	def test_python_requirements_without_apps(self, _use_uv):
		with TemporaryDirectory() as bench_dir:
			setup = Bench(bench_dir).setup
			with patch.object(setup, "pip") as pip, patch.object(setup, "run") as run:
				setup.python()

		pip.assert_called_once_with()
		run.assert_not_called()

	def test_macos_python_requirements_pkg_config_path(self):
		pkg_config_path = "/mariadb/lib/pkgconfig"
		frappe_env = {"PKG_CONFIG_PATH": pkg_config_path}
		with (
			TemporaryDirectory() as bench_dir,
			patch("bench.bench.sys.platform", "darwin"),
			patch("bench.utils.app.get_current_frappe_version", return_value=16),
			patch("bench.bench.check_pkg_config"),
			patch("bench.bench.get_mariadb_pkgconfig_path", return_value=pkg_config_path),
			patch("bench.bench.get_app_name", side_effect=lambda _, app: app),
		):
			setup = Bench(bench_dir).setup
			for use_uv, return_codes, expected_envs in (
				(False, [0, 0], [frappe_env, None]),
				(True, [1, 0, 0], [frappe_env, frappe_env, None]),
				(True, [0], [frappe_env]),
			):
				with (
					self.subTest(use_uv=use_uv, return_codes=return_codes),
					patch("bench.bench.use_uv", return_value=use_uv),
					patch.object(setup, "pip"),
					patch.object(setup, "run", side_effect=return_codes) as run,
				):
					setup.python(apps=("frappe", "erpnext"))
					self.assertEqual([call.kwargs["env"] for call in run.call_args_list], expected_envs)
	def test_skip_clone_flags_with_symlink_present(self):
		with patch("bench.utils.system.Bench") as bench_cls, patch(
			"bench.utils.system.get_app"
		) as get_app_call, patch("bench.utils.system.build_assets"):
			bench_obj = MagicMock()
			bench_obj.setup = MagicMock()
			bench_obj.conf = {}
			bench_cls.return_value = bench_obj

			bench_root = os.path.abspath("compat-bench")
			os.makedirs(os.path.join(bench_root, "apps"), exist_ok=True)
			frappe_target = os.path.join(bench_root, "apps", "frappe")
			erpnext_target = os.path.join(bench_root, "apps", "erpnext")
			os.symlink("/tmp", frappe_target)
			os.symlink("/tmp", erpnext_target)
			self.addCleanup(lambda: shutil.rmtree(bench_root, ignore_errors=True))

			from bench.utils.system import init

			init(
				bench_root,
				no_procfile=True,
				no_backups=True,
				skip_assets=True,
				skip_frappe_clone=True,
				skip_erpnext_clone=True,
			)
			get_app_call.assert_not_called()

	def test_no_venv_requires_bench_python(self):
		from bench.bench import BenchSetup

		bench_stub = MagicMock()
		bench_stub.name = "."
		bench_stub.python = "/missing/python"
		setup = BenchSetup(bench_stub)

		prev_no_venv = os.environ.get("BENCH_NO_VENV")
		prev_python = os.environ.get("BENCH_PYTHON")
		try:
			os.environ["BENCH_NO_VENV"] = "1"
			os.environ.pop("BENCH_PYTHON", None)
			with patch("bench.bench.resolve_compat_python", return_value=None):
				with self.assertRaises(Exception):
					setup.env()
		finally:
			if prev_no_venv is None:
				os.environ.pop("BENCH_NO_VENV", None)
			else:
				os.environ["BENCH_NO_VENV"] = prev_no_venv
			if prev_python is None:
				os.environ.pop("BENCH_PYTHON", None)
			else:
				os.environ["BENCH_PYTHON"] = prev_python

	def test_get_effective_python_fallback(self):
		from bench.bench import get_effective_python
		from bench.utils.bench import get_env_cmd

		prev_python = os.environ.get("BENCH_PYTHON")
		try:
			os.environ.pop("BENCH_PYTHON", None)
			get_env_cmd.cache_clear()
			expected = get_env_cmd("python", bench_path=".")
			with patch("bench.bench.resolve_compat_python", return_value=None):
				self.assertEqual(get_effective_python("."), expected)
		finally:
			if prev_python is None:
				os.environ.pop("BENCH_PYTHON", None)
			else:
				os.environ["BENCH_PYTHON"] = prev_python

	def test_cli_bootstrap_sets_dynamic_python(self):
		from bench.cli import setup_compat_bootstrap

		prev_compat_mode = os.environ.get("BENCH_COMPAT_MODE")
		prev_python = os.environ.get("BENCH_PYTHON")
		try:
			os.environ["BENCH_COMPAT_MODE"] = "1"
			os.environ.pop("BENCH_PYTHON", None)
			with patch("bench.cli.resolve_compat_python", return_value="/usr/bin/python3.14"):
				setup_compat_bootstrap()
			self.assertEqual(os.environ.get("BENCH_PYTHON"), "/usr/bin/python3.14")
		finally:
			if prev_compat_mode is None:
				os.environ.pop("BENCH_COMPAT_MODE", None)
			else:
				os.environ["BENCH_COMPAT_MODE"] = prev_compat_mode
			if prev_python is None:
				os.environ.pop("BENCH_PYTHON", None)
			else:
				os.environ["BENCH_PYTHON"] = prev_python

	def test_utils(self):
		self.assertEqual(subprocess.call("bench"), 0)

	def test_init(self, bench_name="test-bench", **kwargs):
		self.init_bench(bench_name, **kwargs)
		app = App("file:///tmp/frappe")
		self.assertTupleEqual(
			(app.mount_path, app.url, app.repo, app.app_name, app.org),
			("/tmp/frappe", "file:///tmp/frappe", "frappe", "frappe", "frappe"),
		)
		self.assert_folders(bench_name)
		self.assert_virtual_env(bench_name)
		self.assert_config(bench_name)
		test_bench = Bench(bench_name)
		app = App("frappe", bench=test_bench)
		self.assertEqual(app.from_apps, True)

	def basic(self):
		try:
			self.test_init()
		except Exception:
			print(self.get_traceback())

	def test_multiple_benches(self):
		for bench_name in ("test-bench-1", "test-bench-2"):
			self.init_bench(bench_name, skip_assets=True)

		self.assert_common_site_config(
			"test-bench-1",
			{
				"webserver_port": 8000,
				"socketio_port": 9000,
				"file_watcher_port": 6787,
				"redis_queue": "redis://127.0.0.1:11000",
				"redis_socketio": "redis://127.0.0.1:13000",
				"redis_cache": "redis://127.0.0.1:13000",
			},
		)

		self.assert_common_site_config(
			"test-bench-2",
			{
				"webserver_port": 8001,
				"socketio_port": 9001,
				"file_watcher_port": 6788,
				"redis_queue": "redis://127.0.0.1:11001",
				"redis_socketio": "redis://127.0.0.1:13001",
				"redis_cache": "redis://127.0.0.1:13001",
			},
		)

	def test_new_site(self):
		bench_name = "test-bench"
		site_name = "test-site.local"
		bench_path = os.path.join(self.benches_path, bench_name)
		site_path = os.path.join(bench_path, "sites", site_name)
		site_config_path = os.path.join(site_path, "site_config.json")

		self.init_bench(bench_name)
		self.new_site(site_name, bench_name)

		self.assertTrue(os.path.exists(site_path))
		self.assertTrue(os.path.exists(os.path.join(site_path, "private", "backups")))
		self.assertTrue(os.path.exists(os.path.join(site_path, "private", "files")))
		self.assertTrue(os.path.exists(os.path.join(site_path, "public", "files")))
		self.assertTrue(os.path.exists(site_config_path))

		with open(site_config_path) as f:
			site_config = json.loads(f.read())

			for key in ("db_name", "db_password"):
				self.assertTrue(key in site_config)
				self.assertTrue(site_config[key])

	def test_get_app(self):
		self.init_bench("test-bench", skip_assets=True)
		bench_path = os.path.join(self.benches_path, "test-bench")
		exec_cmd(f"bench get-app {TEST_FRAPPE_APP} --skip-assets", cwd=bench_path)
		self.assertTrue(os.path.exists(os.path.join(bench_path, "apps", TEST_FRAPPE_APP)))
		app_installed_in_env = TEST_FRAPPE_APP in subprocess.check_output(
			["bench", "pip", "freeze"], cwd=bench_path
		).decode("utf8")
		self.assertTrue(app_installed_in_env)

	def test_get_app_resolve_deps(self):
		FRAPPE_APP = "healthcare"
		self.init_bench("test-bench", skip_assets=True)
		bench_path = os.path.join(self.benches_path, "test-bench")
		exec_cmd(f"bench get-app {FRAPPE_APP} --resolve-deps --skip-assets", cwd=bench_path)
		self.assertTrue(os.path.exists(os.path.join(bench_path, "apps", FRAPPE_APP)))

		states_path = os.path.join(bench_path, "sites", "apps.json")
		self.assertTrue(os.path.exists(states_path))

		with open(states_path) as f:
			states = json.load(f)

		self.assertTrue(FRAPPE_APP in states)

	def test_install_app_from_setup(self):
		app_name = "test-app"
		setup_file_contents = f"""
from setuptools import setup, findpackages
setup(name='{app_name}', version='0.1.0', packages=find_packages())
				"""
		
		from bench.utils.app import get_app_name_from_setup

		parsed_app_name = get_app_name_from_setup(setup_file_contents)

		self.assertEqual(parsed_app_name, app_name)

	def test_install_app(self):
		bench_name = "test-bench"
		site_name = "install-app.test"
		bench_path = os.path.join(self.benches_path, "test-bench")

		self.init_bench(bench_name, skip_assets=True)
		exec_cmd(
			f"bench get-app {TEST_FRAPPE_APP} --branch master --skip-assets", cwd=bench_path
		)

		self.assertTrue(os.path.exists(os.path.join(bench_path, "apps", TEST_FRAPPE_APP)))

		# check if app is installed
		app_installed_in_env = TEST_FRAPPE_APP in subprocess.check_output(
			["bench", "pip", "freeze"], cwd=bench_path
		).decode("utf8")
		self.assertTrue(app_installed_in_env)

		# create and install app on site
		self.new_site(site_name, bench_name)
		installed_app = not exec_cmd(
			f"bench --site {site_name} install-app {TEST_FRAPPE_APP}",
			cwd=bench_path,
			_raise=False,
		)

		if installed_app:
			app_installed_on_site = subprocess.check_output(
				["bench", "--site", site_name, "list-apps"], cwd=bench_path
			).decode("utf8")
			self.assertTrue(TEST_FRAPPE_APP in app_installed_on_site)

	def test_remove_app(self):
		self.init_bench("test-bench", skip_assets=True)
		bench_path = os.path.join(self.benches_path, "test-bench")

		exec_cmd(
			f"bench get-app {TEST_FRAPPE_APP} --branch master --overwrite --skip-assets",
			cwd=bench_path,
		)
		exec_cmd(f"bench remove-app {TEST_FRAPPE_APP}", cwd=bench_path)

		with open(os.path.join(bench_path, "sites", "apps.txt")) as f:
			self.assertFalse(TEST_FRAPPE_APP in f.read())
		self.assertFalse(
			TEST_FRAPPE_APP
			in subprocess.check_output(["bench", "pip", "freeze"], cwd=bench_path).decode("utf8")
		)
		self.assertFalse(os.path.exists(os.path.join(bench_path, "apps", TEST_FRAPPE_APP)))

	def test_switch_to_branch(self):
		self.init_bench("test-bench", skip_assets=True)
		bench_path = os.path.join(self.benches_path, "test-bench")
		app_path = os.path.join(bench_path, "apps", "frappe")

		previous_branch = "version-15"

		successful_switch = not exec_cmd(
			f"bench switch-to-branch {previous_branch} frappe --upgrade",
			cwd=bench_path,
			_raise=False,
		)
		if successful_switch:
			app_branch_after_switch = str(git.Repo(path=app_path).active_branch)
			self.assertEqual(app_branch_after_switch, previous_branch)

		successful_switch = not exec_cmd(
			f"bench switch-to-branch {FRAPPE_BRANCH} frappe --upgrade",
			cwd=bench_path,
			_raise=False,
		)
		if successful_switch:
			app_branch_after_second_switch = str(git.Repo(path=app_path).active_branch)
			self.assertEqual(app_branch_after_second_switch, FRAPPE_BRANCH)


if __name__ == "__main__":
	unittest.main()
