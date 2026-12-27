"""Opens and closes connections to this machine by its own address, some of them with traffic."""

import socket
import subprocess
import sys
import threading
import time

seconds = float(sys.argv[1])
address = subprocess.run(["ipconfig", "getifaddr", "en0"], capture_output=True, text=True).stdout.strip()
listeners = []
for _ in range(200):
    listener = socket.create_server((address, 0), backlog=64)
    listeners.append(listener)


def serve(listener: socket.socket) -> None:
    while True:
        try:
            peer, _ = listener.accept()
            peer.sendall(b"x" * 4096)
            peer.close()
        except OSError:
            return


for listener in listeners:
    threading.Thread(target=serve, args=(listener,), daemon=True).start()
end = time.time() + seconds
made = 0
while time.time() < end:
    for listener in listeners[made % 200 : made % 200 + 5]:
        with socket.create_connection(listener.getsockname(), timeout=5) as made_one:
            made_one.recv(65536)
        made += 1
    time.sleep(0.05)
print(f"{made} connections")
