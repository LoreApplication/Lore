import asyncio, os
from playwright.async_api import async_playwright

HTML = "/home/claude/cardwork/html2"
os.makedirs(HTML, exist_ok=True)


async def _render(jobs, w, h, scale, outdir, full=False):
    os.makedirs(outdir, exist_ok=True)
    async with async_playwright() as p:
        br = await p.chromium.launch(executable_path="/usr/bin/google-chrome", args=["--allow-file-access-from-files"])
        pg = await br.new_page(viewport={"width": w, "height": h}, device_scale_factor=scale)
        for name, html in jobs:
            path = f"{HTML}/{name}.html"
            open(path, "w").write(html)
            await pg.goto(f"file://{path}")
            await pg.evaluate("document.fonts.ready")
            await pg.wait_for_timeout(150)
            await pg.screenshot(path=f"{outdir}/{name}.png", full_page=full)
        await br.close()


def render(jobs, outdir, w=1080, h=1920, scale=1, full=False):
    asyncio.run(_render(jobs, w, h, scale, outdir, full))
    return [f"{outdir}/{n}.png" for n, _ in jobs]
