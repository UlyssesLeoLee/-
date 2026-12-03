#!/usr/bin/env python3
from pathlib import Path
text=(Path(__file__).resolve().parents[1]/'compose.yaml').read_text()
assert '"127.0.0.1:3000:3000"' in text, 'Docker host must not expose open public port'
assert 'ECHO_HOST: 0.0.0.0' in text, 'Docker NAT requires container bind address'
assert 'no-new-privileges:true' in text
print('PASS: Docker guest server accepts loopback NAT without public exposure')
