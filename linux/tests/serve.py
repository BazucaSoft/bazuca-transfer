"""Serves a folder over SFTP, and FTP / FTP with TLS when pyftpdlib is installed, until stopped, for trying the app by
hand: python -m tests.serve /some/folder   (user "tester", password "secret")"""
import importlib.util
import sys
import time

from tests import servers

root = sys.argv[1]
ports = []
if importlib.util.find_spec("pyftpdlib") and importlib.util.find_spec("OpenSSL"):
    ports.append(f"FTP {servers.start_ftp(root)[1]}")
    ports.append(f"FTPES {servers.start_ftp(root, tls=True)[1]}")
ports.append(f"SFTP {servers.start_sftp(root)[1]}")
print(" · ".join(ports) + f" · user {servers.USER} / {servers.PASSWORD}", flush=True)
while True:
    time.sleep(3600)
