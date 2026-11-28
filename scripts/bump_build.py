"""Increment CURRENT_PROJECT_VERSION in Config/Base.xcconfig (`make bump`)."""
import pathlib
import re

path = pathlib.Path(__file__).resolve().parent.parent / "Config/Base.xcconfig"
text = path.read_text()
match = re.search(r"^CURRENT_PROJECT_VERSION = (\d+)$", text, flags=re.M)
number = int(match.group(1)) + 1
path.write_text(text[: match.start(1)] + str(number) + text[match.end(1):])
print(f"Build {number}")
