"""Integration check for Sparkle using local test bundles and an ephemeral key."""
import functools
import http.server
from pathlib import Path
import os
import plistlib
import shutil
import subprocess
import tempfile
import threading
import time
import uuid

os.chdir(Path(__file__).resolve().parents[1])
sdk = Path(subprocess.check_output(["bash", "-ec",
    'source Tools/sparkle.sh; prepare_sparkle; echo "$sparkle_dir"'], text=True).strip())
framework = sdk / "Sparkle.framework"

def run(*args):
    return subprocess.check_output(args, text=True).strip()

def test(host, web, server, mode, exe, public_key, signer):
    uid = "studio.octomark.updateprobe.x" + uuid.uuid4().hex
    base = f"http://127.0.0.1:{server.server_port}/"
    app = host / "UpdateProbe.app"
    def bundle(path, version):
        contents = path / "Contents"
        (contents / "MacOS").mkdir(parents=True)
        shutil.copy2(exe, contents / "MacOS/UpdateProbe")
        run("ditto", framework, contents / "Frameworks/Sparkle.framework")
        info = dict(CFBundleIdentifier=uid, CFBundleExecutable="UpdateProbe",
                    CFBundleName="UpdateProbe", CFBundlePackageType="APPL", LSUIElement=True,
                    CFBundleVersion=version, CFBundleShortVersionString=version,
                    SUFeedURL=base+"appcast.xml", SUPublicEDKey=public_key,
                    SUEnableAutomaticChecks=False, SUVerifyUpdateBeforeExtraction=True,
                    SURequireSignedFeed=True, SURequireFeedBundleIdentifier=True)
        (contents / "Info.plist").write_bytes(plistlib.dumps(info))
        run("codesign", "--force", "--sign", "-", path)

    bundle(app, "1.1.0")
    candidate = host / "new/UpdateProbe.app"
    bundle(candidate, "1.2.0")
    archive = web / "update.zip"
    run("ditto", "-c", "-k", "--keepParent", candidate, archive)
    shutil.rmtree(candidate)
    signature = run(*signer, "-p", archive)
    version = "1.1.0" if mode == "current" else "1.2.0"
    xml = web / "appcast.xml"
    xml.write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel><title>UpdateProbe</title><sparkle:bundleIdentifier>{uid}</sparkle:bundleIdentifier>
<item><title>Version {version}</title><sparkle:version>{version}</sparkle:version>
<enclosure url="{base}update.zip" length="{archive.stat().st_size}" type="application/octet-stream" sparkle:edSignature="{signature}"/>
</item></channel></rss>
''')
    run(*signer, xml)
    if mode == "bad-feed":
        xml.write_bytes(xml.read_bytes().replace(b"Version ", b"Changed "))
    if mode == "bad-archive":
        with archive.open("r+b") as f:
            f.seek(50)
            b = f.read(1)[0]
            f.seek(50)
            f.write(bytes([b ^ 1]))

    run("open", "-n", "-g", app)
    log = host / "events.txt"
    events = ""
    for _ in range(120):
        time.sleep(0.25)
        if log.exists():
            events = log.read_text()
            if any(token in events for token in ("current", "rejected", "started 1.2.0", "configuration error")):
                break
    print(mode, events.strip().replace("\n", " → "), flush=True)
    result = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if mode == "upgrade":
        assert result["CFBundleVersion"] == "1.2.0"
        assert "offer 1.2.0" in events and "flush\nstarted 1.2.0" in events
    else:
        assert result["CFBundleVersion"] == "1.1.0"
        assert ("current" if mode == "current" else "rejected") in events
        assert "flush" not in events
        if mode == "bad-feed":
            assert "offer" not in events and "rejected SUSparkleErrorDomain 1000" in events
        if mode == "bad-archive":
            assert "offer" in events and "rejected SUSparkleErrorDomain 4005" in events
    run("codesign", "--verify", "--deep", "--strict", app)

with tempfile.TemporaryDirectory(prefix="test-updates-") as folder:
    root = Path(folder)
    exe = root / "probe"
    run("xcrun", "swiftc", "-parse-as-library", "-target", os.uname().machine+"-apple-macos26.0", "-swift-version", "5", "-F", sdk,
        "-framework", "Sparkle", "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
        "Sources/InstallDriver.swift", "Tests/UpdateProbe.swift", "-o", exe)
    private = root / "test.key"
    public = run("xcrun", "swift", "-e", '''
import Foundation
import CryptoKit
let key = Curve25519.Signing.PrivateKey()
try key.rawRepresentation.base64EncodedString().write(toFile: CommandLine.arguments[1], atomically:true, encoding:.utf8)
print(key.publicKey.rawRepresentation.base64EncodedString())
''', private)
    signer = [sdk / "bin/sign_update", "--ed-key-file", private]
    for mode in ["current", "bad-feed", "bad-archive", "upgrade"]:
        host = root / mode
        web = host / "web"
        web.mkdir(parents=True)
        handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=str(web))
        with http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
            threading.Thread(target=server.serve_forever, daemon=True).start()
            try:
                test(host, web, server, mode, exe, public, signer)
            finally:
                server.shutdown()
print("UPDATE PASS")
