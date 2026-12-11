"""Generate Ark’s platform and signing-configuration entitlement files for Xcode."""
import plistlib
from pathlib import Path


def main():
    app = Path(__file__).resolve().parents[1]
    config = (app / "Config/Generated/ios.xcconfig").read_text().splitlines()
    container = next((line.split(" = ", 1)[1] for line in config
                      if line.startswith("ARK_CLOUD_CONTAINER = ")), None)
    for platform in ("App", "Mac"):
        target = app / platform / "Ark.generated.entitlements"
        # Ark ships with Hardened Runtime and uses these devices with the user's permission.
        values = {
            "com.apple.security.device.audio-input": True,
            "com.apple.security.device.camera": True,
            "com.apple.security.personal-information.location": True,
        } if platform == "Mac" else {}
        if container:
            values["com.apple.developer.icloud-container-identifiers"] = [container]
            values["com.apple.developer.icloud-services"] = ["CloudKit"]
        write_entitlements(target, values)
        if platform == "Mac":
            write_entitlements(app / "Mac/Ark.release.generated.entitlements", {
                **values,
                "com.apple.developer.web-browser.public-key-credential": True,
            })


def write_entitlements(target, values):
    data = plistlib.dumps(values)
    if not target.exists() or target.read_bytes() != data:
        target.write_bytes(data)


if __name__ == "__main__":
    main()
