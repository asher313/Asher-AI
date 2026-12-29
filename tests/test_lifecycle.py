"""start-all, stop-all and guard against a stand-in launchctl.

These scripts decide whether closing the app really frees the model's memory,
so the cases are the ways that could look done without being done.
"""

import os
import pathlib
import shutil
import subprocess
import time

import pytest

ROOT = pathlib.Path(__file__).parent.parent
pytestmark = pytest.mark.skipif(not shutil.which("zsh"), reason="needs zsh")

# Registered jobs are files in $JOBS. bootout takes $UNLOAD seconds to finish,
# like a real 16 GB unload, and bootstrap fails while the old job still exists.
LAUNCHCTL = """#!/bin/sh
name=$(basename -- "$2"); echo "$1 $name $3" >> "$JOBS/../calls"
case $1 in
  bootstrap) j=$(basename "$3" .plist); [ -e "$JOBS/$j" ] && exit 5; touch "$JOBS/$j" ;;
  kickstart) [ "$2" = -k ] && name=$(basename "$3"); [ -e "$JOBS/$name" ] ;;
  print) [ -e "$JOBS/$name" ] || exit 113; [ "$name" = "$DEAD" ] || echo "	pid = 1" ;;
  bootout) [ -e "$JOBS/$name" ] || exit 3; (sleep "$UNLOAD"; rm -f "$JOBS/$name") >/dev/null 2>&1 & ;;
esac
"""
CURL = '#!/bin/sh\nprintf "%s" "$HTTP"\n'
# ps reports the app as alive while $HOME/app-alive exists.
PS = '#!/bin/sh\n[ -e "$HOME/app-alive" ] && echo "/Applications/Asher AI.app/Contents/MacOS/Asher AI"\n'

SERVICES = {f"com.asher.{s}" for s in ("model", "litellm", "rag", "chat-ui")}


@pytest.fixture
def mac(tmp_path):
    lab = tmp_path / "ai-lab"
    shutil.copytree(ROOT / "bin", lab / "bin")
    (lab / "config").mkdir()
    (lab / "config/model.env").write_text("MODEL_LABEL=Test\nMODEL_PORT=8200\n")
    (lab / "bin/model-ready.sh").write_text("#!/bin/zsh\nexit 0\n")
    jobs_dir = tmp_path / "jobs"
    jobs_dir.mkdir()
    fake = tmp_path / "fake"
    fake.mkdir()
    for name, body in (("launchctl", LAUNCHCTL), ("curl", CURL), ("ps", PS)):
        (fake / name).write_text(body)
        (fake / name).chmod(0o755)

    class Mac:
        home = tmp_path
        env = {**os.environ, "HOME": str(tmp_path), "JOBS": str(jobs_dir), "UNLOAD": "0.7", "HTTP": "200",
               "DEAD": "", "PATH": f"{fake}:{os.environ['PATH']}"}

        def popen(self, script, **env):
            return subprocess.Popen([shutil.which("zsh"), str(lab / "bin" / script)], env={**self.env, **env},
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)

        def run(self, script, **env):
            p = self.popen(script, **env)
            out, _ = p.communicate(timeout=60)
            return p.returncode, out

        def jobs(self):
            return {f.name for f in jobs_dir.iterdir()}

    return Mac()


def test_stop_waits_until_the_services_are_gone(mac):
    assert mac.run("start-all.sh")[0] == 0
    assert mac.jobs() == SERVICES
    code, out = mac.run("stop-all.sh")
    assert code == 0, out
    assert mac.jobs() == set()


def test_stop_touches_only_our_services(mac):
    (mac.home / "jobs/com.example.other").touch()
    mac.run("start-all.sh")
    mac.run("stop-all.sh")
    assert mac.jobs() == {"com.example.other"}


def test_reopening_during_shutdown_ends_up_running(mac):
    mac.run("start-all.sh")
    stop = mac.popen("stop-all.sh")
    time.sleep(0.3)
    code, out = mac.run("start-all.sh")
    stop.communicate(timeout=30)
    assert code == 0 and "ERROR" not in out, out
    time.sleep(1)
    assert mac.jobs() == SERVICES


def test_a_service_that_dies_is_reported_quickly(mac):
    t = time.time()
    code, out = mac.run("start-all.sh", HTTP="000", DEAD="com.asher.model")
    assert code == 1 and "com.asher.model stopped while starting" in out
    assert time.time() - t < 20


def test_guard_stops_everything_when_the_app_is_killed(mac):
    (mac.home / "app-alive").touch()
    mac.run("start-all.sh", ASHER_APP_PID="4242")
    guard = mac.popen("guard.sh")
    time.sleep(1.5)
    assert guard.poll() is None and SERVICES <= mac.jobs()  # the app is alive: hands off
    (mac.home / "app-alive").unlink()
    guard.communicate(timeout=30)
    assert not SERVICES & mac.jobs()


def test_guard_is_armed_only_by_the_app(mac):
    mac.run("start-all.sh")
    assert "com.asher.guard" not in (mac.home / "calls").read_text()
    mac.run("start-all.sh", ASHER_APP_PID="4242")
    assert "kickstart -k gui/" in (mac.home / "calls").read_text()
