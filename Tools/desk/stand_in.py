"""A stand-in for a Kairos desktop: it answers with what three versions answered to a paired phone, for the tap tests testDesk*.

The answers (2.3.5.json, 2.4.0-beta.2.json, round-table.json) were recorded from an empty throwaway copy of each version with a made-up
account. Added by hand: one made-up piece of work that needs the person. A route nobody recorded answers 404 and is named in the log.
Usage: python3 stand_in.py <log file>. Ports 8601 (2.3.5), 8602 (2.4.0-beta.2), 8603 (the round table), 8604 (the same with its
round table switched off), this computer only.
"""
import json
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).parent
LOG = open(sys.argv[1], "a", encoding="utf-8", buffering=1)


def serve(port, name, table=None):
    known = json.loads((HERE / f"{name}.json").read_text(encoding="utf-8"))
    known["/api/front-desk/work?resolved=1"]["groups"]["needs_input"] = [
        {"id": "w1", "thread_id": "w1", "title": "Plan the ride", "state": "needs_input", "next_step": "Which Saturday?", "updated_at": time.time()}]
    known["/api/front-desk/work?resolved=1"]["needs_input_count"] = 1
    if table is not None:
        known["/api/front-desk/companion"]["page"]["table"] = table
        name += ", table " + ("on" if table else "off")

    class Answer(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def reply(self):
            length = int(self.headers.get("Content-Length") or 0)
            if length:
                self.rfile.read(length)
            path = self.path if self.command == "GET" else f"{self.command} {self.path}"
            if path == "/api/chat/live/events":
                return self.live()
            found = known.get(path, known.get(path.split("?")[0]))
            status, body = (404, {"detail": "Not Found"}) if found is None else (found, {"detail": "Not Found"}) if isinstance(found, int) else (200, found)
            LOG.write(f"{name} {status} {path}{'' if found is not None else '  (not recorded)'}\n")
            data = json.dumps(body).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def live(self):
            """The live stream: nothing is running, and nothing happens."""
            LOG.write(f"{name} 200 {self.path}\n")
            self.close_connection = True
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Connection", "close")
            self.end_headers()
            try:
                self.wfile.write(b'data: {"type": "snapshot", "runs": {}}\n\n')
                while True:
                    self.wfile.flush()
                    time.sleep(5)
                    self.wfile.write(b": keepalive\n\n")
            except OSError:
                pass

        do_GET = do_POST = do_PATCH = do_PUT = do_DELETE = reply

        def log_message(self, *_):
            pass

    ThreadingHTTPServer(("127.0.0.1", port), Answer).serve_forever()


for port, name in ((8601, "2.3.5"), (8602, "2.4.0-beta.2")):
    threading.Thread(target=serve, args=(port, name), daemon=True).start()
threading.Thread(target=serve, args=(8604, "round-table", False), daemon=True).start()
serve(8603, "round-table")
