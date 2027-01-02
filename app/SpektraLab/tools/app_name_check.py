#!/usr/bin/env python3
"""Verify the installed/exported app's names, not source keys.

The x-main edition is named SpektraX in every language."""
import plistlib
import sys
from pathlib import Path

NAME = "SpektraX"
app = Path(sys.argv[1]).resolve()
bundles = [app]
problems = []
for bundle in bundles:
    try:
        contents = bundle / "Contents" if (bundle / "Contents").is_dir() else bundle
        resources = contents / "Resources" if (contents / "Resources").is_dir() else contents
        info = plistlib.loads((contents / "Info.plist").read_bytes())
        if info.get("CFBundleDisplayName") != NAME:
            problems.append(f"{bundle.name}: fallback display name is not {NAME}")
        if info.get("CFBundleName") != NAME:
            problems.append(f"{bundle.name}: bundle name is not {NAME}")
        if info.get("CFBundleDevelopmentRegion") != "en":
            problems.append(f"{bundle.name}: unsupported languages do not have the English fallback")
        for language in ("en", "zh-Hans", "zh-Hant", "ja"):
            data = (resources / f"{language}.lproj/InfoPlist.strings").read_bytes()
            # Xcode may emit UTF-16 XML with a UTF-8 declaration.
            if data.startswith((b"\xff\xfe", b"\xfe\xff")):
                data = data.decode("utf-16").encode("utf-8")
            table = plistlib.loads(data)
            for key in ("CFBundleDisplayName", "CFBundleName"):
                if table.get(key) != NAME:
                    problems.append(f"{bundle.name}: {language} {key} is not {NAME}")
            for key, value in table.items():
                if "Spek " in value or value.startswith("Spek") and not value.startswith(NAME):
                    problems.append(f"{bundle.name}: {language} {key} still says Spek")
    except (OSError, ValueError) as error:
        problems.append(f"{bundle.name}: incomplete localized metadata ({type(error).__name__})")
if problems:
    sys.exit("FAIL: " + "\n".join(problems))
print(f"PASS: {' and '.join(b.name for b in bundles)} are {NAME} in all bundled languages")
