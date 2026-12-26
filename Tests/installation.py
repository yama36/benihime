"""Exercise install/update/rollback/remove in a disposable, unprivileged tree.

System mutations and service queries are replaced only in test copies. Codesign,
install, plutil and the staged sudoers syntax check use the real macOS tools.
"""
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LABEL = "com.github.yama36.benihime"

FAKES = r"""
fake_admin() {
    if [[ -e "$LAB/pkg-only" ]]; then
        [[ "$*" == "-n -- $LAB/helpers/benihime-pmset off" ]] || exit 98
        [[ -x "$LAB/helpers/benihime-pmset" && -f "$LAB/rules/benihime" ]] || exit 99
        print 0 > "$LAB/sleep"
        return 0
    fi
    [[ "$1" == -v ]] && return 0
    [[ "$1" == /bin/zsh || "$1" == fake_power ]] || exit 90
    SUDO_UID="$UID" "$@"
}
fake_power() {
    case "$*" in
        "-g batt") [[ ! -e "$LAB/desktop" ]] && print InternalBattery || print AC ;;
        "-g")
            if [[ -f "$LAB/unset" ]]; then print "Currently in use:"
            else print "SleepDisabled $(<"$LAB/sleep")"; fi ;;
        "-a disablesleep 0") print 0 > "$LAB/sleep" ;;
        *) exit 91 ;;
    esac
}
fake_registry() {
    if [[ "$(<"$LAB/sleep")" == 1 ]]; then print '"SleepDisabled" = Yes'
    else print '"SleepDisabled" = No'; fi
}
fake_agent() {
    case "$1" in
        print)
            if [[ "$2" == "gui/$UID" ]]; then return 0; fi
            [[ -f "$LAB/running" ]] || return 1
            if [[ -f "$LAB/pending-stop" ]]; then
                print 0 > "$LAB/sleep"
                print 0 > "$LAB/Awake"
                print 0 > "$LAB/ManagedSleepDisabled"
                /bin/rm -f "$LAB/pending-stop"
            fi
            print "state = running" ;;
        bootstrap)
            [[ ! -e "$LAB/no-start" ]] || return 92
            [[ -f "$3" && -f "$LAB/rules/benihime" ]] || return 93
            touch "$LAB/running"
            if [[ -f "$LAB/stop-during-install" ]]; then touch "$LAB/pending-stop"; fi
            local enabled=1
            if [[ -f "$LAB/Awake" ]]; then enabled=$(<"$LAB/Awake"); fi
            print "$enabled" > "$LAB/sleep"
            print "$enabled" > "$LAB/ManagedSleepDisabled" ;;
        bootout) /bin/rm -f "$LAB/running" ;;
        enable) ;;
        *) exit 94 ;;
    esac
}
fake_restore() {
    [[ "$1" == --restore-brightness && -f "$LAB/SavedPanelBrightness" ]] || exit 96
    [[ ! -e "$LAB/restore-fails" ]] || return 97
    [[ ! -e "$LAB/restore-ignored" ]] || return 0
    /bin/mv "$LAB/SavedPanelBrightness" "$LAB/restored"
}
fake_forget() {
    [[ $# == 1 && "$1" == --forget-update-access && ! -e "$LAB/rules/benihime" ]] || exit 100
    [[ ! -e "$LAB/locked" ]] || return 101
    /bin/rm -f "$LAB/update-token"
}
fake_defaults() {
    case "$1" in
        read) [[ -e "$LAB/$3" ]] || return 1; /bin/cat "$LAB/$3" ;;
        write) print 0 > "$LAB/$3" ;;
        delete) /bin/rm -f "$LAB/Awake" "$LAB/ManagedSleepDisabled" ;;
        *) exit 95 ;;
    esac
}
"""


def run_tests(lab, packed=None):
    scripts = lab / "scripts"
    home = lab / "user & test"
    for directory in [scripts, home, lab / "helpers", lab / "rules"]:
        directory.mkdir(mode=0o700)
    source = packed / "bundle" if packed else ROOT
    shutil.copytree(source / "dist/benihime.app", lab / "dist/benihime.app")
    shutil.copy2(source / "dist/benihime-pmset", lab / "dist/benihime-pmset")

    def sandbox(file):
        text = file.read_text()
        if file.name == "postinstall":
            as_user = '/bin/launchctl asuser "$owner_id" /usr/bin/sudo -n -H -u "#$owner_id"'
            assert text.count(as_user) == 1
            text = text.replace(as_user, "")
        substitutions = {
            "/usr/bin/sudo ": "fake_admin ",
            "/usr/bin/defaults ": "fake_defaults ",
            '"$app/Contents/MacOS/benihime" --restore-brightness': "fake_restore --restore-brightness",
            '"$app/Contents/MacOS/benihime" --forget-update-access': "fake_forget --forget-update-access",
            "/usr/bin/pgrep ": "/usr/bin/false ",
            "/usr/bin/pmset ": "fake_power ",
            "/usr/sbin/ioreg ": "fake_registry ",
            "/bin/launchctl ": "fake_agent ",
            "/usr/bin/stat -f %u /dev/console": "print $UID",
            "./scripts/build-app.sh": '[[ ! -e "$LAB/pkg-only" ]]',
            "/Library/PrivilegedHelperTools/": "$LAB/helpers/",
            "/private/etc/sudoers.d/": "$LAB/rules/",
            "/private/var/tmp/benihime.XXXXXXXX": "$LAB/stage.XXXXXXXX",
            "/private/var/tmp/benihime-pkg.XXXXXXXX": "$LAB/stage-pkg.XXXXXXXX",
            "/usr/sbin/chown -R root:wheel": "/usr/bin/true",
            "in /Library /private /private/etc ": "in ",
            "-o root -g wheel ": "",
            'stat -f %u "$directory")" == 0': 'stat -f %u "$directory")" == "$UID"',
            "== 0:0:": '== "$UID:$GID:"',
            "$EUID == 0": "$EUID != 0",
            "/usr/sbin/visudo -c -q": '[[ ! -e "$LAB/bad-config" ]]',
            "/bin/sleep 0.5": ":",
        }
        for old, new in substitutions.items():
            text = text.replace(old, new)
        for forbidden in ["/usr/bin/sudo ", "/usr/bin/pmset ", "/bin/launchctl ", "/private/etc/sudoers.d/",
                          "/Library/PrivilegedHelperTools/", "/usr/bin/defaults ", "/usr/sbin/chown ",
                          "/private/var/tmp/", '"$app/Contents/MacOS/benihime" --']:
            assert forbidden not in text
        return FAKES + text

    for file in ["session.zsh", "install.sh", "privileged.zsh"]:
        (scripts / file).write_text(sandbox(source / "scripts" / file))
    (scripts / "uninstall.sh").write_text(sandbox(source / "dist/benihime.app/Contents/Resources/uninstall.sh"))
    if packed:
        package = lab / "Installer Scripts"
        shutil.copytree(lab / "dist", package / "bundle/dist")
        shutil.copytree(scripts, package / "bundle/scripts")
        (package / "postinstall").write_text(sandbox(packed / "postinstall"))

    def run(action="install", succeeds=True, volume="/"):
        command = [scripts / (action + ".sh")]
        if action == "package":
            command = [package / "postinstall", "benihime.pkg", "/", volume]
        result = subprocess.run(
            ["/bin/zsh", "-f", *command],
            cwd=lab, env={"HOME": str(home), "LAB": str(lab), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"},
            capture_output=True, text=True, timeout=30,
        )
        if (result.returncode == 0) != succeeds:
            raise AssertionError(f"{action} returned {result.returncode}\n{result.stdout}\n{result.stderr}")
        return result.stderr

    app = home / "Applications/benihime.app"
    agent = home / "Library/LaunchAgents" / (LABEL + ".plist")
    helper = lab / "helpers/benihime-pmset"
    rule = lab / "rules/benihime"
    sleep = lab / "sleep"
    token = lab / "update-token"
    files = [app, agent, helper, rule, lab / "running"]
    sleep.write_text("0\n")
    (lab / "desktop").touch()
    assert "MacBook" in run(succeeds=False)
    (lab / "desktop").unlink()
    (lab / "unset").touch()
    sleep.write_text("1\n")
    assert "SleepDisabled" in run(succeeds=False)
    sleep.write_text("0\n")
    assert not any(path.exists() for path in files)
    (lab / "no-start").touch()
    errors = run(succeeds=False)
    assert not any(path.exists() for path in files), ([str(p) for p in files if p.exists()], errors[-2300:])
    (lab / "no-start").unlink()
    run()
    assert all(path.exists() for path in files)
    assert sleep.read_text().strip() == "1"
    (lab / "unset").unlink()
    assert rule.stat().st_mode & 0o777 == 0o440
    assert helper.stat().st_mode & 0o777 == 0o755

    token.touch()
    (lab / "stop-during-install").touch()
    run()
    assert all(path.exists() for path in files)
    assert sleep.read_text().strip() == "0" and (lab / "Awake").read_text().strip() == "0"
    (lab / "stop-during-install").unlink()
    run()
    assert sleep.read_text().strip() == "0"
    old = (rule.read_bytes(), helper.read_bytes())
    (lab / "bad-config").touch()
    run(action="uninstall", succeeds=False)
    assert (rule.read_bytes(), helper.read_bytes()) == old
    (lab / "bad-config").unlink()
    helper.write_bytes(b"unrecognized")
    assert "helper changed" in run(action="uninstall", succeeds=False)
    helper.write_bytes(old[1])
    run()
    backup = lab / "SavedPanelBrightness"
    backup.write_text("0.625")
    for mode in ["restore-fails", "restore-ignored"]:
        (lab / mode).touch()
        assert "輝度" in run(action="uninstall", succeeds=False)
        assert app.exists() and backup.exists() and rule.exists() and helper.exists()
        (lab / mode).unlink()
    assert token.exists()
    run(action="uninstall")
    assert not token.exists()
    assert not backup.exists() and (lab / "restored").read_text() == "0.625"
    assert not any(path.exists() for path in files)
    run(action="uninstall")
    run()
    (lab / "locked").touch()
    token.touch()
    assert "更新用トークンを削除できません" in run("uninstall")
    assert token.exists() and not any(path.exists() for path in files)
    (lab / "locked").unlink()
    token.unlink()
    if packed:
        # Simulate the entire Installer script, including fail-closed checks,
        # the root/user hand-off, an update and failure restoration.
        (lab / "pkg-only").touch()
        assert "起動ディスク" in run("package", False, "/Volumes/Other")
        (lab / "desktop").touch()
        assert "MacBook" in run("package", False)
        (lab / "desktop").unlink()
        sleep.write_text("1\n")
        assert "SleepDisabled" in run("package", False)
        sleep.write_text("0\n")
        assert not any(path.exists() for path in files)
        (lab / "no-start").touch()
        errors = run("package", False)
        assert "LaunchAgent" in errors, errors
        assert not any(path.exists() for path in files), ([str(p) for p in files if p.exists()], errors[-2200:])
        (lab / "no-start").unlink()
        run("package")
        assert all(path.exists() for path in files)
        assert sleep.read_text().strip() == "1"
        token.touch()
        run("package")
        assert sleep.read_text().strip() == "1"
        (lab / "Awake").write_text("0\n")
        run("package")
        assert sleep.read_text().strip() == "0"
        previous = [rule, helper, agent, app / "Contents/MacOS/benihime"]
        before = [file.read_bytes() for file in previous]
        (lab / "no-start").touch()
        assert "LaunchAgent" in run("package", False)
        assert [file.read_bytes() for file in previous] == before
        assert not list(lab.glob("stage*"))
        (lab / "no-start").unlink()
        run("package")
        assert all(path.exists() for path in files)
        (lab / "pkg-only").unlink()
        assert token.exists()
        run("uninstall")
        assert not token.exists()
        assert not any(path.exists() for path in files)
        print("OK  expanded package, system disk, laptop, first run, ON/OFF updates, rollback and uninstall")
    app.symlink_to(home)
    assert "シンボリックリンク" in run(succeeds=False)
    assert home.is_dir()
    print("OK  isolated install, ON, auto-OFF at launch, OFF update, failed start, rollback, tamper checks, brightness recovery and removal")


if __name__ == "__main__":
    if os.geteuid() == 0 or not __debug__:
        raise SystemExit("Use a non-root Python interpreter with assertions enabled")
    with tempfile.TemporaryDirectory(dir=ROOT / ".build", prefix="install-") as directory:
        run_tests(Path(directory), Path(sys.argv[1]) if len(sys.argv) > 1 else None)
