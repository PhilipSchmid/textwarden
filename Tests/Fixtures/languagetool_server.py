"""Local HTTP fault cases for LanguageToolRecoveryTests. Prints its port when ready."""
import json
import socket
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length", "0")))
        case = self.path.split("/")[1]
        data = json.dumps({"matches": []}).encode()
        if case == "stall":
            time.sleep(4)
        if case == "redirect":
            self.send_response(307)
            self.send_header("Location", "/unexpected/v2/check")
            self.end_headers()
            return
        if case == "busy":
            self.send_response(503)
            self.send_header("Retry-After", "15")
            self.end_headers()
            return
        if case == "malformed":
            data = b"<html>Loading</html>"
        if case == "incomplete":
            data = b'{"matches":[],"warnings":{"incompleteResults":true}}'
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        if case == "large-stream":
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            chunk = b"x" * 65536
            for _ in range(80):
                self.wfile.write(b"10000\r\n" + chunk + b"\r\n")
            self.wfile.write(b"0\r\n\r\n")
            return
        length = {"oversized": 10_000_000, "interrupted": 5000}.get(case, len(data))
        self.send_header("Content-Length", str(length))
        self.end_headers()
        if case == "oversized":
            self.wfile.write(b" " * 2048)
            self.wfile.flush()
            time.sleep(4)
        self.wfile.write(data)
        self.wfile.flush()
        if case == "interrupted":
            self.connection.shutdown(socket.SHUT_RDWR)

    def log_message(self, *_):
        pass


class Fixture(ThreadingHTTPServer):
    # A LAN-interface run accepts only this Mac's own connection.
    def verify_request(self, request, client_address):
        return client_address[0] == self.server_address[0]

    def handle_error(self, request, client_address):
        # Cancellation and the body cap intentionally disconnect clients mid-write.
        pass


with Fixture((sys.argv[1], 0), Handler) as server:
    print(server.server_port, flush=True)
    server.serve_forever()
