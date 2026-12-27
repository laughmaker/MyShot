"""Verify the packaged helper over the same JSON protocol used by NSH, without requesting access."""
import json
from pathlib import Path
import select
import subprocess
import sys

worker = Path(sys.argv[1]).resolve(strict=True)
if worker.name != 'ShotEngine' or worker.parent.name != 'worker':
    raise ValueError('Expected the packaged ShotEngine executable')

with subprocess.Popen([str(worker)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0) as proc:
    def send(cmd):
        data = json.dumps({'cmd': cmd, 'options': {'history': False}})
        proc.stdin.write((data + '\n').encode())
        proc.stdin.flush()

    def receive(expected):
        if not select.select([proc.stdout], [], [], 10)[0]:
            raise TimeoutError(expected)
        reply = json.loads(proc.stdout.readline())
        if reply.get('event') != expected:
            raise RuntimeError(f'Expected {expected}, received {reply.get("event")}')
        if expected in ('hello', 'permissions'):
            display = reply.get('display', {})
            if set(display) != {'solid', 'contrast', 'still', 'glass'} or any(type(v) != bool for v in display.values()):
                raise ValueError('Invalid display options')
            keys = {'screen', 'access', 'camera', 'mic'}
            if set(reply['flags']) != keys or any(type(v) != bool for v in reply['flags'].values()):
                raise ValueError('Invalid permission response')

    try:
        receive('hello')
        send('config')
        send('check')
        receive('permissions')
        send('finish')
        receive('recording')
        receive('finished')
        proc.stdin.close()
        if proc.wait(timeout=6) != 0:
            raise RuntimeError('ShotEngine failed to shut down')
        print('✓ 包内进程启动、配置、权限查询和退出')
    finally:
        if proc.poll() is None:
            proc.terminate()
            proc.wait(timeout=5)
