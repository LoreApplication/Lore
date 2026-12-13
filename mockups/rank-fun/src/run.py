import asyncio, sys, os
from playwright.async_api import async_playwright
sys.path.insert(0, "/home/claude/rankfun")
import s_rank
OUT = "/home/claude/rankfun/out"; os.makedirs(OUT, exist_ok=True); os.makedirs("/home/claude/rankfun/html", exist_ok=True)
async def main(names):
    async with async_playwright() as p:
        br = await p.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--allow-file-access-from-files"])
        pg = await br.new_page(viewport={"width": 393, "height": 852}, device_scale_factor=3)
        for n in names:
            path = f"/home/claude/rankfun/html/{n}.html"; open(path, "w").write(s_rank.SCREENS[n]())
            await pg.goto(f"file://{path}"); await pg.evaluate("document.fonts.ready"); await pg.wait_for_timeout(120)
            await pg.screenshot(path=f"{OUT}/{n}.png"); print(n)
        await br.close()
asyncio.run(main(sys.argv[1:] or list(s_rank.SCREENS)))
