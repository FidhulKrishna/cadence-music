#!/usr/bin/env python3
"""Entrypoint to launch the Cadence Companion Server."""

from __future__ import annotations

import signal
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from cadence_server.config import ServerConfig, detect_capabilities
from cadence_server.server import create_server


def main() -> None:
    config = ServerConfig.from_env(base_dir=ROOT)
    httpd, app = create_server(config)
    caps = detect_capabilities()

    print(f"Cadence Companion Server listening on http://{config.host}:{config.port}")
    print(f"Data directory: {config.data_dir.resolve()}")
    print(f"Auth token enabled: {'yes' if config.api_token else 'no (set CADENCE_API_TOKEN for remote access)'}")
    print(f"Optional media tools: {caps}")

    def _shutdown(signum, frame):  # noqa: ARG001
        print("\nShutting down Cadence Companion Server...")
        httpd.shutdown()
        app.close()
        sys.exit(0)

    signal.signal(signal.SIGINT, _shutdown)
    signal.signal(signal.SIGTERM, _shutdown)
    httpd.serve_forever()


if __name__ == "__main__":
    main()
