"""Run on macOS with a signed release directory, e.g. dist/1.2.1/release."""
from pathlib import Path
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
release = Path(sys.argv[1]).resolve()
source = (root / "install.sh").read_text()
archive, = release.glob("OctoMark-*-macos-arm64.zip")

# Only the test copy has mock commands. The published installer uses the system
# PATH and fixed GitHub endpoints, with no environment overrides for either.
with tempfile.TemporaryDirectory(prefix="OctoMark install ") as folder:
    home = Path(folder)
    apps = home / "Applications"
    app = apps / "OctoMark.app"
    assets = home / "assets"
    bin_dir = home / "bin"
    bin_dir.mkdir()
    for name, body in {
        "curl": '''while [[ "$1" != --output ]]; do shift; done
cp "$HOME/assets/${3##*/}" "$2"''',
        "ditto": '''/usr/bin/ditto "$@"
app="$4/OctoMark.app"
/usr/bin/xattr -w com.apple.quarantine '0083;664b2211;OctoMarkTest;' "$app"
/usr/bin/xattr -w com.apple.quarantine '0083;664b2211;OctoMarkTest;' "$app/Contents/MacOS/OctoMark"
/usr/bin/xattr -w studio.octomark.test keep "$app"
if [[ -e "$HOME/tamper" ]]; then echo broken >> "$app/Contents/Resources/Licenses.txt"; fi''',
        "xattr": '''echo "$*" >> "$HOME/trust"
exec /usr/bin/xattr "$@"''',
        "open": '''echo "$1" >> "$HOME/opened"''',
        "xcode-select": '''if [[ -e "$HOME/no-tools" ]]; then exit 1; fi
exec /usr/bin/xcode-select "$@"''',
    }.items():
        script = bin_dir / name
        script.write_text("#!/bin/bash\nset -eu\n"+body+"\n")
        script.chmod(0o700)
    installer = home / "install.sh"
    installer.write_text(source.replace("export PATH=", 'export PATH="$HOME/bin":')
                         .replace(" /Applications/OctoMark.app;", ' "$HOME/system/OctoMark.app";'))
    trust = home / "trust"
    opened = home / "opened"

    def run(label, *args, success=True, installs=False):
        trust.unlink(missing_ok=True)
        opened.unlink(missing_ok=True)
        result = subprocess.run(["/bin/bash", installer, *args], capture_output=True,
                                text=True, env=dict(os.environ, HOME=folder, TMPDIR=folder))
        assert (result.returncode == 0) == success, (label, result.stdout, result.stderr)
        assert trust.exists() == installs and opened.exists() == (installs and not args), label
        assert not list(apps.glob(".octomark-install.*")) and not list(home.glob(".octomark-install.*"))
        if installs:
            for target in (app, app / "Contents/MacOS/OctoMark"):
                attrs = subprocess.check_output(["/usr/bin/xattr", target], text=True)
                assert "com.apple.quarantine" not in attrs.splitlines()
            assert subprocess.check_output(["/usr/bin/xattr", "-p", "studio.octomark.test", app]).strip() == b"keep"
        print("PASS", label, flush=True)

    shutil.copytree(release, assets)
    run("只校验，不安装", "--verify-only")
    run("首次安装并请求启动", installs=True)
    assert opened.read_text().strip() == str(app)
    (app / "preserve").touch()
    run("保留已有应用")
    assert (app / "preserve").exists()
    shutil.rmtree(app)
    app.symlink_to(home / "missing")
    run("保留原有符号链接", success=False)
    assert app.is_symlink()
    app.unlink()
    (home / "no-tools").touch()
    run("无开发工具时匹配预置指纹，安装后不打开", "--no-open", installs=True)
    shutil.rmtree(app)
    sums = assets / "SHA256SUMS"
    original = sums.read_bytes()
    sums.write_bytes(original + b"\n")
    run("无开发工具时拒绝未知校验文件", success=False)
    (home / "no-tools").unlink()
    sums.write_bytes(original)
    (home / "tamper").touch()
    run("解压后应用被篡改", success=False)
    (home / "tamper").unlink()
    for name in [archive.name, "appcast.xml"]:
        data = (assets / name).read_bytes()
        modified = data + b"!"
        (assets / name).write_bytes(modified)
        run("拒绝校验失败的 "+name, success=False)
        sums.write_bytes(original.replace(hashlib.sha256(data).hexdigest().encode(),
                                          hashlib.sha256(modified).hexdigest().encode()))
        run("即使校验文件同时被修改也拒绝 "+name, success=False)
        sums.write_bytes(original)
        (assets / name).write_bytes(data)
    assert not app.exists()
