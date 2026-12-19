# bridge_log.py
#
# The bridge runs in a hidden window (start_bridge.vbs), so everything it
# prints used to vanish. setup() keeps every print() and every error
# traceback in a timestamped, size-capped log file next to the code:
#
#     logs/bridge.log      (bridge.py: punches sent, syncs, blocks/restores)
#     logs/enroll_api.log  (enroll_api.py: enrollments, refused origins)
#
# Each file rolls over at 5 MB and keeps 5 old copies (~30 MB max per file),
# so it can never fill the disk. Nothing else about the bridge changes.

import logging
import os
import sys
from logging.handlers import RotatingFileHandler

LOG_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "logs")


class _StreamToLog:
    """File-like object that turns written text into log lines."""

    def __init__(self, logger, level, original):
        self.logger = logger
        self.level = level
        self.original = original      # still echo to the console, if any
        self._buffer = ""

    def write(self, text):
        try:
            if self.original is not None:
                self.original.write(text)
        except Exception:
            pass
        self._buffer += text
        while "\n" in self._buffer:
            line, self._buffer = self._buffer.split("\n", 1)
            if line.strip():
                self.logger.log(self.level, line.rstrip())
        return len(text)

    def flush(self):
        try:
            if self.original is not None:
                self.original.flush()
        except Exception:
            pass

    def isatty(self):
        return False


def setup(name):
    """Send print() and errors of this process to logs/<name>.log.
    Never raises: if the log file can't be opened, the bridge runs as before."""
    try:
        os.makedirs(LOG_DIR, exist_ok=True)
        handler = RotatingFileHandler(
            os.path.join(LOG_DIR, f"{name}.log"),
            maxBytes=5 * 1024 * 1024, backupCount=5, encoding="utf-8",
        )
        handler.setFormatter(logging.Formatter(
            "%(asctime)s %(levelname)-5s [%(threadName)s] %(message)s",
            "%Y-%m-%d %H:%M:%S",
        ))
        logger = logging.getLogger(name)
        logger.setLevel(logging.INFO)
        logger.addHandler(handler)
        logger.propagate = False

        # Library loggers (Flask/werkzeug request lines) go to the same file.
        root = logging.getLogger()
        root.setLevel(logging.INFO)
        root.addHandler(handler)

        sys.stdout = _StreamToLog(logger, logging.INFO, sys.__stdout__)
        sys.stderr = _StreamToLog(logger, logging.ERROR, sys.__stderr__)
        logger.info("===== %s started (pid %s) =====", name, os.getpid())
    except Exception as e:  # logging must never stop the bridge
        try:
            sys.__stderr__.write(f"Log setup failed, continuing without file log: {e}\n")
        except Exception:
            pass
