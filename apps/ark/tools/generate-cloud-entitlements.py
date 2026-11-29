"""Apply the optional Ark CloudKit capability after XcodeGen creates the base Mac entitlements."""
import plistlib
from pathlib import Path


def main():
    app = Path(__file__).resolve().parents[1]
    config = (app / "Config/Generated/ios.xcconfig").read_text().splitlines()
    container = next((line.split(" = ", 1)[1] for line in config
                      if line.startswith("ARK_CLOUD_CONTAINER = ")), None)
    for platform in ("App", "Mac"):
        target = app / platform / "Ark.generated.entitlements"
        values = plistlib.loads(target.read_bytes()) if platform == "Mac" else {}
        for key in ("com.apple.developer.icloud-container-identifiers", "com.apple.developer.icloud-services"):
            values.pop(key, None)
        if container:
            values["com.apple.developer.icloud-container-identifiers"] = [container]
            values["com.apple.developer.icloud-services"] = ["CloudKit"]
        data = plistlib.dumps(values)
        if not target.exists() or target.read_bytes() != data:
            target.write_bytes(data)


if __name__ == "__main__":
    main()
