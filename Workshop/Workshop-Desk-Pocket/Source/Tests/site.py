from http.server import ThreadingHTTPServer,SimpleHTTPRequestHandler
from functools import partial
from threading import Thread
import os,subprocess
class Handler(SimpleHTTPRequestHandler):
    def log_message(self,*args):pass
with ThreadingHTTPServer(('127.0.0.1',0),partial(Handler,directory='../Site')) as server:
    thread=Thread(target=server.serve_forever,daemon=True)
    thread.start()
    try:subprocess.run(['node','Tests/site.cjs'],check=True,env={**os.environ,'WORKSHOP_BASE':'http://127.0.0.1:%d/hand-me-down/'%server.server_port})
    finally:server.shutdown();thread.join()
