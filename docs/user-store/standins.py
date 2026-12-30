"""Runs dist/UIDemo in headless Chrome with stand-ins for Google's and Apple's servers. See README.md here."""
import asyncio,json,base64,subprocess,sys,os,re,urllib.request,urllib.parse,time,threading,functools,http.server
import websockets
import tempfile,shutil
S=tempfile.mkdtemp(prefix='jynx-user-store-')  # the served copy and the screenshots
shutil.copytree(os.path.join(os.path.dirname(os.path.abspath(__file__)),'../../dist/UIDemo'),S+'/site')
SIGN_IN='<script>opener.postMessage({ckSession:"session-1"},"*");setTimeout(()=>close(),200)</script>'
CLOSED='<script>setTimeout(()=>close(),200)</script>'  # as if the user closed it
def apple_window(html): open(S+'/site/apple.html','w').write(html)
apple_window(SIGN_IN)
print('screenshots in',S)
class H(http.server.SimpleHTTPRequestHandler):
    def log_message(self,*a): pass
srv=http.server.ThreadingHTTPServer(('127.0.0.1',0),functools.partial(H,directory=S+'/site')); port=srv.server_port
threading.Thread(target=srv.serve_forever,daemon=True).start()
GIS='''window.google={accounts:{oauth2:{initTokenClient(c){window.__gis=c;return{requestAccessToken(o){
 window.__prompts=(window.__prompts||[]).concat([o.prompt+"/active="+navigator.userActivation.isActive]);
 setTimeout(()=>window.__deny?c.error_callback({type:"popup_closed"}):c.callback({access_token:"tok",expires_in:3599,scope:c.scope}),50)}}}}}};'''
drive={}  # id -> dict
apple={'rec':None,'tag':0}
log=[];EXPIRED=False
def google(method,url,body):
    u=urllib.parse.urlparse(url);q=urllib.parse.parse_qs(u.query);fid=u.path.split('/files')[-1].strip('/')
    if u.path.startswith('/upload'):
        if method=='POST':
            parts=body.split('\r\n\r\n'); fid='f%d'%(len(drive)+1); text=parts[2].rsplit('\r\n--',1)[0]
            assert json.loads(parts[1].split('\r\n--')[0])['parents']==['appDataFolder']
            drive[fid]={'text':text,'rev':1}; return 200,json.dumps({'id':fid})
        drive[fid]['text']=body; drive[fid]['rev']+=1; return 200,'{}'
    if method=='DELETE': drive.pop(fid,None); return 204,''
    if not fid: assert q['spaces']==['appDataFolder']; return 200,json.dumps({'files':[{'id':k,'headRevisionId':str(v['rev']),'createdTime':k} for k,v in drive.items()]})
    if fid not in drive: return 404,'{}'
    if q.get('alt'): return 200,drive[fid]['text']
    return 200,json.dumps({'id':fid,'headRevisionId':str(drive[fid]['rev'])})
def cloudkit(method,url,body):
    u=urllib.parse.urlparse(url);q=urllib.parse.parse_qs(u.query)
    log.append((method,u.path.split('/development/')[-1],q.get('ckWebAuthToken'),body[:200] if body else None))
    if EXPIRED or 'ckWebAuthToken' not in q and 'ckSession' not in q:
        return 421,json.dumps({'uuid':'x','serverErrorCode':'AUTHENTICATION_REQUIRED','reason':'auth','redirectURL':'http://127.0.0.1:%d/apple.html'%port})
    if 'users' in u.path: return 200,json.dumps({'userRecordName':'_u'})
    b=json.loads(body)
    if 'lookup' in u.path:
        r=apple['rec']
        return 200,json.dumps({'records':[r or {'recordName':b['records'][0]['recordName'],'reason':'nf','serverErrorCode':'NOT_FOUND'}]})
    op=b['operations'][0];r=op['record'];t=op['operationType'];cur=apple['rec']
    if 'elete' in t: apple['rec']=None; return 200,json.dumps({'records':[{'recordName':r['recordName'],'deleted':True}]})
    if (t=='create' and cur) or (t=='update' and cur and cur['recordChangeTag']!=r.get('recordChangeTag')):
        return 200,json.dumps({'records':[{'recordName':r['recordName'],'reason':'c','serverErrorCode':'CONFLICT'}]})
    apple['tag']+=1; r['recordChangeTag']='t%d'%apple['tag']; apple['rec']=r; log.append(('op',t)); return 200,json.dumps({'records':[r]})
class Page:
    async def open(self,ws):
        self.ws=await websockets.connect(ws,max_size=None);self.n=0;self.wait={};self.console=[]
        self.t=asyncio.create_task(self.read())
        for m in('Page.enable','Runtime.enable'): await self.cmd(m)
        await self.cmd('Fetch.enable',patterns=[{'urlPattern':p} for p in('*googleapis.com*','*accounts.google.com*','*api.apple-cloudkit.com*','*feedbackws*')])
    async def read(self):
        async for m in self.ws:
            m=json.loads(m)
            if 'id' in m: self.wait.pop(m['id']).set_result(m)
            elif m['method']=='Fetch.requestPaused': asyncio.create_task(self.serve(m['params']))
            elif m['method']=='Runtime.consoleAPICalled': self.console.append(' '.join(str(a.get('value',a.get('description'))) for a in m['params']['args']))
            elif m['method']=='Runtime.exceptionThrown': self.console.append('EXC '+json.dumps(m['params'])[:600])
    async def cmd(self,method,**p):
        self.n+=1;i=self.n;f=asyncio.get_event_loop().create_future();self.wait[i]=f
        await self.ws.send(json.dumps({'id':i,'method':method,'params':p}));r=await asyncio.wait_for(f,20)
        if 'error' in r: print('CDP',method,r['error'])
        return r.get('result',{})
    async def serve(self,p):
        r=p['request'];url=r['url'];body=r.get('postData');ty='application/json'
        try:
            if r['method']=='OPTIONS': code,text=200,''
            elif 'gsi/client' in url: code,text,ty=200,GIS,'text/javascript'
            elif 'googleapis' in url:
                assert r['headers'].get('Authorization')=='Bearer tok',r['headers']
                code,text=google(r['method'],url,body); log.append((r['method'],url[:150],code))
            elif 'feedbackws' in url: code,text=200,'{}'
            else: code,text=cloudkit(r['method'],url,body)
        except Exception as e: print('SERVE',repr(e),url); code,text=500,'{}'
        await self.cmd('Fetch.fulfillRequest',requestId=p['requestId'],responseCode=code,responseHeaders=[{'name':k,'value':v} for k,v in(('Access-Control-Allow-Origin','*'),('Access-Control-Allow-Headers','*, authorization, content-type'),('Access-Control-Allow-Methods','*, PATCH, DELETE'),('Content-Type',ty))],body=base64.b64encode(text.encode()).decode())
    async def js(self,e): return (await self.cmd('Runtime.evaluate',expression=e,returnByValue=True,awaitPromise=True)).get('result',{}).get('value')
    async def click(self,x,y,wait=1.0):
        await self.cmd('Input.dispatchMouseEvent',type='mouseMoved',x=x,y=y)
        await self.cmd('Input.dispatchMouseEvent',type='mousePressed',x=x,y=y,button='left',buttons=1,clickCount=1)
        await self.cmd('Input.dispatchMouseEvent',type='mouseReleased',x=x,y=y,button='left',clickCount=1)
        await asyncio.sleep(wait)
    async def shot(self,name):
        d=await self.cmd('Page.captureScreenshot',format='png');open(f'{S}/{name}.png','wb').write(base64.b64decode(d['data']))
    async def store(self): return json.loads(await self.js('JSON.stringify({...localStorage})'))
async def start():
    prof=S+'/prof%d'%os.getpid()
    ch=subprocess.Popen(['google-chrome','--headless=new','--remote-debugging-port=0','--user-data-dir='+prof,'--window-size=560,720','--enable-unsafe-swiftshader','--no-first-run','--disable-popup-blocking' if os.environ.get('NOBLOCK') else '--no-default-browser-check','about:blank'],stderr=subprocess.PIPE,text=True)
    for line in ch.stderr:
        m=re.search(r'127.0.0.1:(\d+)/',line)
        if m: break
    dp=m.group(1); threading.Thread(target=lambda:ch.stderr.read(),daemon=True).start()
    t=[x for x in json.load(urllib.request.urlopen(f'http://127.0.0.1:{dp}/json')) if x['type']=='page'][0]
    p=Page();await p.open(t['webSocketDebuggerUrl']);await p.cmd('Page.navigate',url=f'http://127.0.0.1:{port}/')
    await asyncio.sleep(6);return ch,p
