import standins as D
from standins import *
async def main():
    ch,p=await start()
    try:
        apple_window(CLOSED)
        await p.click(68,178); await p.click(368,563,3); await p.click(165,370,4); await p.shot('p0'); print('closed',apple['rec'] is not None)
        apple_window(SIGN_IN)
        await p.click(165,370,4); print('again',apple['rec'] is not None,p.console)
        D.EXPIRED=True; await p.click(415,195,1); await p.click(68,222,4); await p.shot('p1'); await p.click(390,563,3); await p.shot('p2')
        log.clear(); D.EXPIRED=False; await p.click(210,270,4); await p.shot('p3'); print(apple['rec'] and apple['rec']['recordChangeTag'],log,p.console)
    finally: ch.terminate()
asyncio.run(main())
