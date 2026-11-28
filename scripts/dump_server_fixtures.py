"""Regenerate the app's API fixtures from the real Laundry Hub server.

A pytest module that runs inside a checkout of thermitehash/ha-laundry-hub (v0.2.3 or
later) and writes real websocket responses as JSON. Copy it into the server's tests/
folder and run it with the server's test toolchain (Python 3.14, requirements_test.txt):

    cp scripts/dump_server_fixtures.py ../ha-laundry-hub/tests/test_zz_dump_fixtures.py
    cd ../ha-laundry-hub && FIXTURE_OUT=$PWD/../laundry-hub-ios/Packages/LaundryKit/Tests/LaundryAPITests/Fixtures/server \
        pytest tests/test_zz_dump_fixtures.py
    rm tests/test_zz_dump_fixtures.py

Then diff Fixtures/server/*.json against the hand-built fixtures and update the decoders
if anything moved. Signed photo URLs and timestamps vary per run; the shapes are what matter.
"""

from __future__ import annotations

import json
import os
from pathlib import Path
from typing import Any

from homeassistant.core import HomeAssistant

from .test_app_api import ALEX, clients, garments, member, setup  # noqa: F401  (member is a fixture)

OUT = Path(os.environ.get("FIXTURE_OUT", "fixtures-out"))


def write(name: str, message: dict[str, Any]) -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    body = message.get("result") if message.get("success") else message
    (OUT / f"{name}.json").write_text(json.dumps(body, indent=2, sort_keys=True))


async def test_dump(hass: HomeAssistant, hass_ws_client: Any, member: Any) -> None:
    # Member owner comes from the person linked to the HA user (the `member` fixture).
    hub = await setup(hass, app_access="household")
    mine, theirs = garments(hub)
    admin, kid = await clients(hass, hass_ws_client, member)

    write("api_info_admin", await admin("api_info"))
    write("api_info_member", await kid("api_info"))
    data = await admin("data")
    write("data_admin", data)
    write("data_member", await kid("data"))
    rev = data["result"]["rev"]

    await admin("garment/update", garment_id=mine.id, name="Alex hoodie (renamed)")
    await admin("garment/delete", garment_id=theirs.id)
    write("changes", await admin("changes", since_rev=rev))
    write("changes_reset", await admin("changes", since_rev=10**9))

    write("tap_unknown", await admin("tap", uid="99AABBCC", source="phone", device_name="Kitchen"))
    known = await kid("tap", uid=mine.uids[0], source="phone", device_name="Kitchen")
    write("tap_known", known)
    action = known["result"]["available_actions"][-1]
    write("tap_applied", await kid("tap", uid=mine.uids[0], source="phone", device_name="Kitchen", action=action))

    write("error_conflict", await admin("garment/update", garment_id=mine.id, name="x", if_rev=1))
    assert ALEX
