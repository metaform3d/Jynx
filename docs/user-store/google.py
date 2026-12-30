from standins import *
def d(): 
    return {k:(v['rev'],[t['done'] for t in json.loads(json.loads(v['text'])['items']['todo'])['tasks']]) for k,v in drive.items()}
async def main():
    ch,p=await start()
    try:
        await p.click(68,178); await p.click(368,563,3)
        await p.js('window.__deny=true'); await p.click(186,322,1.5); await p.shot('g0'); print('denied',(await p.store())['jynx-ui/user.userstore'])
        await p.js('window.__deny=false')
        await p.click(186,346,2); await p.shot('g1'); print('prompts',await p.js('JSON.stringify(window.__prompts)')); print('drive',d())
        print('session',await p.js('JSON.stringify({...sessionStorage})')); print((await p.store())['jynx-ui/user.userstore'])
        # reload: signed in still; another device changed it
        doc=json.loads(drive['f1']['text']); todo=json.loads(doc['items']['todo']); todo['tasks'][3]['done']=True; doc['items']['todo']=json.dumps(todo); drive['f1']['text']=json.dumps(doc); drive['f1']['rev']+=1
        await p.cmd('Page.reload'); await asyncio.sleep(6); await p.shot('g2')
        log.clear(); await p.click(68,222,4); print('after change',d(),log)
        # token refused
        await p.js('for(const k of Object.keys(sessionStorage))if(k.startsWith("jynx-google"))sessionStorage[k]="1 tok"')
        await p.cmd('Page.reload'); await asyncio.sleep(6); await p.click(68,134,1); await p.shot('g3'); await p.click(400,563,3); await p.shot('g4')
        print(p.console)
    finally: ch.terminate()
asyncio.run(main())
