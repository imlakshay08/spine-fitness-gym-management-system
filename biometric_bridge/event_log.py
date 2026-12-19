# event_log.py
#
# Reports the moments worth knowing about (a member's finger switched off or
# back on, the machine busy, the internet down, an enrollment) to Rails, so
# the owner can read them on the website's "Entry Logs" page from anywhere.
#
# Built so it can never get in the way of the gate or of attendance:
#   - emit() only appends to an in-memory queue and returns immediately;
#   - one background thread posts the queue every few seconds;
#   - if Rails is unreachable or does not know /api/bridge_events yet, the
#     events simply wait (newest MAX_QUEUED kept) and go out later;
#   - every error is swallowed.
# Rails turns these into plain sentences; this side only sends facts.

import threading
import time
from collections import deque
from datetime import datetime

import requests
from config import RAILS_API_BASE, API_HEADERS, COMP_CODE, DEVICE_SN

MAX_QUEUED = 500
BATCH_SIZE = 50
SEND_EVERY_SECONDS = 10

_queue = deque(maxlen=MAX_QUEUED)
_lock = threading.Lock()
_sender_started = False
_once_keys = {}          # key -> date, so "once per day" events are not repeated
_website_down_since = None


def emit(kind, **details):
    """Queue one event. Never raises, never blocks."""
    try:
        event = {"kind": kind, "at": datetime.now().isoformat(timespec="seconds")}
        event.update({k: v for k, v in details.items() if v is not None})
        with _lock:
            _queue.append(event)
        _ensure_sender()
    except Exception:
        pass


def emit_once_per_day(key, kind, **details):
    """For conditions the sync sees every minute (e.g. a member who needs to
    re-enroll): report them once a day, not 1,440 times."""
    today = datetime.now().date()
    with _lock:
        if _once_keys.get(key) == today:
            return
        _once_keys[key] = today
    emit(kind, **details)


def website_failed():
    """Called when a request to Rails fails at the network level."""
    global _website_down_since
    with _lock:
        if _website_down_since is None:
            _website_down_since = datetime.now()


def website_ok():
    """Called after a request to Rails succeeds; reports a finished outage."""
    global _website_down_since
    with _lock:
        since, _website_down_since = _website_down_since, None
    if since is not None and (datetime.now() - since).total_seconds() >= 60:
        emit("internet_back", down_since=since.isoformat(timespec="seconds"))


def flush(timeout=5):
    """Try to send what is queued right now (used just before the bridge exits)."""
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if not _send_batch():
            break


def _ensure_sender():
    global _sender_started
    with _lock:
        if _sender_started:
            return
        _sender_started = True
    threading.Thread(target=_sender_loop, name="EventSender", daemon=True).start()


def _sender_loop():
    while True:
        time.sleep(SEND_EVERY_SECONDS)
        try:
            while _send_batch():
                pass
        except Exception:
            pass


def _send_batch():
    """Post up to BATCH_SIZE events. True if some were delivered and more may be waiting."""
    with _lock:
        batch = list(_queue)[:BATCH_SIZE]
    if not batch:
        return False
    try:
        r = requests.post(
            f"{RAILS_API_BASE}/api/bridge_events",
            headers=API_HEADERS,
            json={"compcode": COMP_CODE, "device_sn": DEVICE_SN, "events": batch},
            timeout=15,
        )
    except Exception:
        return False
    if r.status_code != 200:
        return False   # e.g. page not deployed yet: keep them and retry later
    with _lock:
        for _ in range(min(len(batch), len(_queue))):
            _queue.popleft()
    return True
