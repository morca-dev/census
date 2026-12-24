"""A local GH Archive for scripts/test-gaps.sh.

    python3 tests/fake_archive.py DIR PORT_FILE       serves DIR
    python3 tests/fake_archive.py --hour DIR DAY HOUR writes an hour's file

Binds 127.0.0.1 on a free port and writes it to PORT_FILE. A file DIR hasn't
is a 404, as in the archive. An hour's file has a few events, whose stars
differ by the hour, so a day without one has other rows.
"""

import gzip
import json
import os
import sys
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer


class Handler(SimpleHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass


def write_hour(root, day, hour):
    lines = []
    for i in range(hour + 1):
        lines.append(json.dumps({
            "id": str(1000 * hour + i),
            "type": "WatchEvent",
            "actor": {"id": i, "login": f"u{i}"},
            "repo": {"id": 1, "name": "owner/repo"},
            "payload": {"action": "started"},
            "public": True,
            "created_at": f"{day}T{hour:02}:00:{i:02}Z",
        }, separators=(",", ":")))
    path = os.path.join(root, f"{day}-{hour}.json.gz")
    with gzip.open(path, "wt") as f:
        f.write("\n".join(lines) + "\n")


if sys.argv[1] == "--hour":
    write_hour(sys.argv[2], sys.argv[3], int(sys.argv[4]))
else:
    server = ThreadingHTTPServer(("127.0.0.1", 0), partial(Handler, directory=sys.argv[1]))
    with open(sys.argv[2] + ".tmp", "w") as f:
        f.write(str(server.server_address[1]))
    os.rename(sys.argv[2] + ".tmp", sys.argv[2])
    server.serve_forever()
