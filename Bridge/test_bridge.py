import asyncio, json, ssl, unittest
from unittest.mock import patch
from websockets.asyncio.client import connect
from websockets.exceptions import ConnectionClosed
import bridge as b
import tempfile
from pathlib import Path

class Relay(unittest.IsolatedAsyncioTestCase):
    async def test_session(self):
        with tempfile.TemporaryDirectory(dir=None if b.WIN else '/tmp') as d:
            state=Path(d)
            import shutil
            for f in ['mac.pem','mac.key']:
                shutil.copyfile(b.STATE/f,state/f)
            (state/'local.key').write_text('mock-local')
            (state/'phone.key').write_text('test')
            with patch.multiple(b,STATE=state,SOCK=state/'socket',PORT=0,address=lambda:'127.0.0.1'):
                import socket
                with socket.socket() as s:
                    s.bind(('127.0.0.1',0))
                    b.PORT=s.getsockname()[1]
                server=asyncio.create_task(b.serve())
                try:
                    for _ in range(100):
                        if b.SOCK.exists() or b.TCP: break
                        await asyncio.sleep(.02)
                    if b.TCP: await asyncio.sleep(.35)
                    else: self.assertTrue(b.SOCK.exists())
                    if server.done(): await server
                    ctx=ssl.create_default_context(cafile=str(state/'mac.pem'))
                    ctx.check_hostname=False
                    def client():
                        return connect(f'wss://127.0.0.1:{b.PORT}/phone',ssl=ctx,proxy=None)
                    async with client() as ws:
                        await ws.send('wrong')
                        with self.assertRaises(ConnectionClosed): await ws.recv()
                    async with client() as ws:
                        await ws.send('test:abc')
                        self.assertEqual(await ws.recv(),'ready')
                        async with client() as duplicate:
                            await duplicate.send('test:other')
                            with self.assertRaises(ConnectionClosed): await duplicate.recv()
                        msg_text='请用手机计算 123 × 456'
                        call=asyncio.create_task(asyncio.to_thread(b.call,'task',{'text':msg_text}))
                        self.assertEqual(json.loads(await ws.recv())['op'],'health')
                        await ws.send(json.dumps(dict(build='83',ready=True,ai_allowed=True,signed_in=True)))
                        task=json.loads(await asyncio.wait_for(ws.recv(),3))
                        self.assertEqual((task['op'],task['text']),('task',msg_text))
                        uid=task['task_id']
                        await ws.send(json.dumps(dict(task_id=uid,status='connecting')))
                        self.assertEqual((await call)['task_id'],uid)
                        for op in ['task_status','task_cancel']:
                            poll=asyncio.create_task(asyncio.to_thread(b.call,op,dict(task_id=uid)))
                            message=json.loads(await ws.recv())
                            self.assertEqual((message['op'],message['task_id']),(op,uid))
                            await ws.send(json.dumps(dict(task_id=uid,status='running' if op=='task_status' else 'cancelled',terminal=op=='task_cancel')))
                            self.assertEqual((await poll)['task_id'],uid)
                        cached=await asyncio.to_thread(b.call,'task_status',dict(task_id=uid))
                        self.assertEqual(cached['status'],'cancelled')
                        for op,args in [('screen',{}),('home',{}),('tap',dict(x=.1,y=.2)),('swipe',dict(x=.1,y=.2,endX=.3,endY=.4)),('type',dict(text='test')),('stop',{})]:
                            req=dict(method='tools/call',params=dict(name='iphone_'+op,arguments=args))
                            response=asyncio.create_task(asyncio.to_thread(b.mcp,req))
                            msg=json.loads(await asyncio.wait_for(ws.recv(),2))
                            self.assertEqual(msg.pop('op'),op)
                            self.assertTrue(msg.pop('expires')>0)
                            self.assertEqual(msg,args)
                            await ws.send(json.dumps(dict(jpeg='YWJj') if op=='screen' else dict(sent=True)))
                            result=await response
                            self.assertFalse(result['isError'])
                            if op=='screen': self.assertEqual(result['content'][1]['type'],'image')
                finally:
                    server.cancel()
                    await asyncio.gather(server,return_exceptions=True)

    def test_no_replay(self):
        tmp=tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        state=patch.object(b,'STATE',Path(tmp.name))
        state.start()
        self.addCleanup(state.stop)
        with patch.object(b,'rpc',side_effect=[dict(connected=True),dict(build='83',ready=True,ai_allowed=True,signed_in=True),TimeoutError()]) as calls:
            result=b.call('task',dict(text='打开计算器'))
            self.assertIn('error',result)
            self.assertIn('task_id',result)
            self.assertEqual(calls.call_count,3)
        with patch.object(b,'rpc',side_effect=[dict(connected=True),dict(build='83',ready=True,ai_allowed=False,signed_in=True)]) as calls:
            self.assertIn('error',b.call('task',dict(text='打开计算器')))
            self.assertEqual(calls.call_count,2)

    def test_inputs(self):
        for op,args in [('tap',dict(x=1,y=.5)),('type',dict(text='中文')),('type',dict(text='a'*33)),('swipe',{}),('home',dict(op='tap'))]:
            with self.assertRaises(ValueError): b.call(op,args)

if __name__=='__main__': unittest.main()
