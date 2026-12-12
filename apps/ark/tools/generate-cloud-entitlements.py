"""Generate Ark’s platform and signing-configuration entitlement files for Xcode."""
import plistlib
from pathlib import Path


def main():
    app = Path(__file__).resolve().parents[1]
    config = (app / "Config/Generated/ios.xcconfig").read_text().splitlines()
    container = next((line.split(" = ", 1)[1] for line in config
                      if line.startswith("ARK_CLOUD_CONTAINER = ")), None)
    cloud = {
        "com.apple.developer.icloud-container-identifiers": [container],
        "com.apple.developer.icloud-services": ["CloudKit"],
    } if container else {}
    mac = {
        "com.apple.security.device.audio-input": True,
        "com.apple.security.device.camera": True,
        "com.apple.security.personal-information.location": True,
    }
    # vx-bot/NOTE: Ark Dev has a separate Mac bundle ID and no iCloud profile.
    write_entitlements(app / "App/Ark.generated.entitlements", cloud)
    write_entitlements(app / "Mac/Ark.generated.entitlements", mac)
    write_entitlements(app / "Mac/Ark.release.generated.entitlements", {
        **mac,
        **cloud,
        "com.apple.developer.web-browser.public-key-credential": True,
    })


def write_entitlements(target, values):
    data = plistlib.dumps(values)
    if not target.exists() or target.read_bytes() != data:
        target.write_bytes(data)


if __name__ == "__main__":
    main()
