"""Loopback-only CDP fixture: test actual HTTP/WebSocket transport without a browser."""
import base64
import hashlib
import http.server
import json
import struct
import sys
from pathlib import Path

class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    def log_message(self, *_):
        pass
    def do_GET(self):
        if self.path == '/json/list':
            port = self.server.server_port
            body = json.dumps([
                {'id': 'unique', 'type': 'page', 'url': 'https://example.com', 'webSocketDebuggerUrl': f'ws://127.0.0.1:{port}/devtools/page/unique'},
                {'id': 'duplicate', 'type': 'page', 'url': 'https://duplicate.test', 'webSocketDebuggerUrl': f'ws://127.0.0.1:{port}/devtools/page/duplicate'},
            ]).encode()
            self.send_response(200)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        elif self.headers.get('Upgrade', '').lower() == 'websocket':
            key = self.headers['Sec-WebSocket-Key']
            accept = base64.b64encode(hashlib.sha1((key + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').encode()).digest()).decode()
            self.send_response(101)
            self.send_header('Upgrade', 'websocket')
            self.send_header('Connection', 'Upgrade')
            self.send_header('Sec-WebSocket-Accept', accept)
            self.end_headers()
            for _ in range(2):
                first = self.rfile.read(2)
                if len(first) != 2: return
                size = first[1] & 127
                if size == 126: size = struct.unpack('!H', self.rfile.read(2))[0]
                if size == 127: size = struct.unpack('!Q', self.rfile.read(8))[0]
                mask = self.rfile.read(4) if first[1] & 128 else None
                payload = self.rfile.read(size)
                if mask: payload = bytes(c ^ mask[i % 4] for i, c in enumerate(payload))
                request = json.loads(payload)
                result = {'usedSize': 1048576, 'totalSize': 2097152} if request['method'] == 'Runtime.getHeapUsage' else {'nodes': 17, 'documents': 2, 'jsEventListeners': 4}
                response = json.dumps({'id': request['id'], 'result': result}).encode()
                header = bytes([0x81, len(response)]) if len(response) < 126 else bytes([0x81, 126]) + struct.pack('!H', len(response))
                self.wfile.write(header + response)
                self.wfile.flush()
            self.close_connection = True
        else:
            self.send_error(404)

server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
Path(sys.argv[1]).write_text(str(server.server_port))
server.serve_forever()
