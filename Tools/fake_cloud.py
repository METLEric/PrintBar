#!/usr/bin/env python3
"""A pretend Bambu cloud on 127.0.0.1 for testing PrintBar. HTTP on PORT, MQTT on PORT+1.

Sign-in code: 123456. Controls (POST): /sim/report {serial, print}, /sim/drop, /sim/expire,
/sim/online {serial, online}. GET /sim/log returns what the app sent.
"""
import json, socketserver, struct, sys, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 18900
TOKEN = "sim-token"
lock = threading.RLock()
expired = False
log, clients = [], []
devices = [
    {"dev_id": "SIMX1C", "name": "Workshop X1C", "dev_product_name": "X1 Carbon", "online": True},
    {"dev_id": "SIMP1S", "name": "Office P1S", "dev_product_name": "P1S", "online": True},
    {"dev_id": "SIMH2D", "name": "Garage H2D", "dev_product_name": "H2D", "online": False},
]
state = {
    "SIMX1C": {"command": "push_status", "gcode_state": "RUNNING", "stg_cur": 4, "mc_percent": 62,
               "mc_remaining_time": 74, "layer_num": 148, "total_layer_num": 240, "subtask_name": "bracket_v3",
               "nozzle_temper": 219.7, "nozzle_target_temper": 220, "bed_temper": 55, "bed_target_temper": 55},
    "SIMP1S": {"command": "push_status", "gcode_state": "IDLE", "stg_cur": 255, "mc_percent": 100,
               "nozzle_temper": 24, "nozzle_target_temper": 0, "bed_temper": 23, "bed_target_temper": 0},
    "SIMH2D": {},
}


def publish(serial, fields):
    topic = f"device/{serial}/report".encode()
    body = struct.pack("!H", len(topic)) + topic + json.dumps({"print": fields}).encode()
    n, size = len(body), b""
    while True:
        n, digit = divmod(n, 128)
        size += bytes([digit | (0x80 if n else 0)])
        if not n:
            break
    for c in list(clients):
        if serial in c.serials:
            c.request.sendall(b"\x30" + size + body)


class MQTT(socketserver.StreamRequestHandler):
    def setup(self):
        super().setup()
        self.serials = set()

    def read_packet(self):
        head = self.rfile.read(1)
        if not head:
            return None
        n = shift = 0
        while True:
            b = self.rfile.read(1)[0]
            n |= (b & 127) << shift
            shift += 7
            if not b & 128:
                return head[0], self.rfile.read(n)

    def handle(self):
        try:
            while packet := self.read_packet():
                kind, body = packet[0] >> 4, packet[1]
                with lock:
                    if kind == 1:
                        parts, i = [], 10
                        while i < len(body):
                            n = struct.unpack("!H", body[i:i + 2])[0]
                            parts.append(body[i + 2:i + 2 + n].decode())
                            i += 2 + n
                        ok = parts[1:] == ["u_777", TOKEN] and not expired
                        log.append(["connect", parts[0].split("-")[0], ok])
                        self.request.sendall(bytes([0x20, 2, 0, 0 if ok else 5]))
                        if not ok:
                            return
                        clients.append(self)
                    elif kind == 8:
                        i = 2
                        while i < len(body):
                            n = struct.unpack("!H", body[i:i + 2])[0]
                            topic = body[i + 2:i + 2 + n].decode()
                            i += 3 + n
                            log.append(["subscribe", topic])
                            self.serials.add(topic.split("/")[1])
                        self.request.sendall(b"\x90\x03" + body[:2] + b"\x00")
                    elif kind == 3:
                        n = struct.unpack("!H", body[:2])[0]
                        topic, payload = body[2:2 + n].decode(), json.loads(body[2 + n:])
                        log.append(["publish", topic, payload])
                        serial = topic.split("/")[1]
                        if state.get(serial):
                            publish(serial, state[serial])
                    elif kind == 12:
                        self.request.sendall(b"\xd0\x00")
                    elif kind == 14:
                        return
        except OSError:
            pass
        finally:
            if self in clients:
                clients.remove(self)


class HTTP(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def reply(self, status, body):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def authorized(self):
        return self.headers.get("Authorization") == f"Bearer {TOKEN}" and not expired

    def do_GET(self):
        with lock:
            if self.path == "/sim/log":
                return self.reply(200, log)
            log.append(["GET", self.path, self.headers.get("User-Agent")])
            if not self.authorized():
                return self.reply(401, {"code": 4, "error": "Please login."})
            if self.path.endswith("/preference"):
                return self.reply(200, {"uid": 777})
            if self.path.endswith("/bind"):
                return self.reply(200, {"message": "success", "devices": devices})
            self.reply(404, {})

    def do_POST(self):
        global expired
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or "{}")
        with lock:
            if self.path == "/sim/report":
                state[body["serial"]].update(body["print"])
                publish(body["serial"], {"command": "push_status", "msg": 1, **body["print"]})
            elif self.path == "/sim/drop":
                for c in list(clients):
                    c.request.shutdown(2)
            elif self.path == "/sim/expire":
                expired = True
                for c in list(clients):
                    c.request.shutdown(2)
            elif self.path == "/sim/online":
                next(d for d in devices if d["dev_id"] == body["serial"])["online"] = body["online"]
            elif self.path.endswith("/sendemail/code"):
                log.append(["code requested"])
            elif self.path.endswith("/user/login"):
                if body.get("code") != "123456":
                    return self.reply(400, {"code": 2, "error": "Incorrect code"})
                expired = False
                return self.reply(200, {"accessToken": TOKEN, "expiresIn": 7776000})
            else:
                return self.reply(404, {})
            self.reply(200, {})


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = daemon_threads = True


if __name__ == "__main__":
    mqtt = Server(("127.0.0.1", PORT + 1), MQTT)
    threading.Thread(target=mqtt.serve_forever, daemon=True).start()
    print(f"fake cloud: http {PORT}, mqtt {PORT + 1}", flush=True)
    ThreadingHTTPServer(("127.0.0.1", PORT), HTTP).serve_forever()
