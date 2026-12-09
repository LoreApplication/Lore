"""Record the App Preview take: start simctl recordVideo, launch the `preview` demo,
then stop the recorder with SIGINT (the Ctrl-C the spec asks for) so the .mov is finalized.

usage: python3 record.py <udid> <out.mov> [seconds]
"""
import signal
import subprocess
import sys
import time

udid, out = sys.argv[1], sys.argv[2]
secs = float(sys.argv[3]) if len(sys.argv) > 3 else 24
bid = "com.noahbutler.LoreApp"

subprocess.run(["xcrun", "simctl", "terminate", udid, bid], capture_output=True)
time.sleep(2)
rec = subprocess.Popen(["xcrun", "simctl", "io", udid, "recordVideo", "--codec=h264", "--force", out])
time.sleep(3)
t0 = time.time()
subprocess.run(["xcrun", "simctl", "launch", udid, bid, "-LoreDemoMode", "-LoreDemoScreen", "preview"], check=True)
print(f"launched {time.time() - t0:.2f}s after recording start (+3s warmup)")
time.sleep(secs)
rec.send_signal(signal.SIGINT)
print("recorder exit", rec.wait(timeout=60))
