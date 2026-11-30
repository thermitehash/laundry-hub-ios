# API fixtures (Laundry Hub v0.2.3)

Responses shaped exactly like the server's, built from
`thermitehash/ha-laundry-hub` at **5f4fc0c** (PR #6, "v0.2.3: App API for the iPhone app"):

- `websocket.py` (`ws_api_info`, `ws_data` + `filter_for`, `ws_changes`, `ws_tap`, `ws_photo_url`, the
  conflict error in `_with_hub`), `hub.garment_view` / `zone_view` / `snapshot`, `purchases.view`,
  `revs.stamp`, and the examples in `docs/app-api.md`.
- Values (UIDs, names, revs) follow `tests/test_app_api.py` where it has them.

The server's tests build these in Python, not as JSON files, so they were transcribed by hand.
`scripts/dump_server_fixtures.py` regenerates them from the server's own test harness (needs Python 3.14 and
the server's `requirements_test.txt`). Re-run it and diff whenever the server's API changes.

## v0.3.16 (app 1.7): per-card purchase review

`purchase_card_review.json` and `review_values.json` are transcribed from `prefill.py` (`extracted`, `view`) and
`websocket.py` (`ws_purchases_review_values`) on `claude/laundry-hub-build-rmcoqp` at **345c555** (PR #30). The
card's last review field (`fit_note`, no `value`) is deliberately malformed: decoding skips it.
