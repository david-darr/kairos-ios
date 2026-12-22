"""Fails when a chat's messages arrive after the chat itself (it used to open empty, then fade its rows in).

Reads the recordings of Tools/screens/chat-open.txt and measures, for each, the time from the moment Home starts to
slide away until the messages are in their final place. The slide takes about half a second; each recording has its
own limit below. Usage: python3 check_chat_open.py <folder of .mp4>
"""
import sys
from pathlib import Path

import cv2
import numpy as np

# The recordings of chats whose messages are at hand the moment they open. (A short sample chat is "Working", so its
# picture never holds still, and the late one is meant to fill in after the push.)
# Seconds allowed for each. A first open also reads and lays out the chat, which on a CI simulator took 0.7 to 1.1 s
# (1.9 s with the row animation); a reopen has it all at hand (0.5 to 0.7 s; 1.2 s with the animation).
CHECKED = {"chat-open-open-long": 1.5, "chat-open-open-cached": 0.9}


def band(frame):
    """The part of the screen the messages fill."""
    height = frame.shape[0]
    return frame[int(height * 0.16):int(height * 0.86)]


def differs(one, two):
    return float(np.abs(band(one) - band(two)).mean()) > 0.6


def opening(frames, times):
    """(when the slide to the chat started, when the messages reached their final place)."""
    settled = len(frames) - 1
    while settled and not differs(frames[settled - 1], frames[-1]):
        settled -= 1
    # Walking back from there, the slide started where Home had last held still for half a second.
    for index in range(settled - 1, 0, -1):
        still = index
        while still and not differs(frames[still - 1], frames[index]):
            still -= 1
        if times[index] - times[still] >= 0.5:
            # An empty screen can hold still too: Home has many times the detail of one.
            if band(frames[index]).std() > 14:
                return times[index], times[settled]
    return times[0], times[settled]


failed = []
for name, allowed in CHECKED.items():
    video = cv2.VideoCapture(str(Path(sys.argv[1]) / f"{name}.mp4"))
    frames, times = [], []
    while True:
        ok, frame = video.read()
        if not ok:
            break
        times.append(video.get(cv2.CAP_PROP_POS_MSEC) / 1000)
        small = cv2.resize(cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY), None, fx=0.33, fy=0.33)
        frames.append(small.astype(np.int16))
    if not frames:
        failed.append(f"{name}: no recording")
        continue
    started, settled = opening(frames, times)
    took = settled - started
    print(f"{name}: Home moves at {started:.2f} s, messages in place at {settled:.2f} s (took {took:.2f} s)")
    if took > allowed:
        failed.append(f"{name}: messages took {took:.2f} s to be in place")
if failed:
    sys.exit("; ".join(failed))
