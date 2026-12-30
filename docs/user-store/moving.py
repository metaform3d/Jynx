from standins import *
async def main():
    ch,p=await start()
    try:
        await p.click(68,178); await p.click(368,563,3); await p.click(186,322,2); print('google',len(drive),apple['rec'] is not None)
        await p.click(165,322,4); await p.shot('m0'); print('moved',len(drive),apple['rec'] is not None,(await p.store())['jynx-ui/user.userstore'])
        d=418; await p.click(197,d,2); await p.shot('m1'); print('deleted google copy',len(drive),apple['rec'] is not None, await p.js('JSON.stringify({...sessionStorage})'))
        await p.click(202,370,3); await p.shot('m2'); await p.click(197,418,3); await p.shot('m3'); print('deleted icloud',len(drive),apple['rec'] is not None,await p.js('JSON.stringify({...sessionStorage})')); print(p.console,log[-6:])
        await p.click(165,370,4); await p.shot('m4'); print('back',apple['rec'] is not None,(await p.store())['jynx-ui/user.userstore'])
    finally: ch.terminate()
asyncio.run(main())
