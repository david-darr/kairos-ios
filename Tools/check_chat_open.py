"""Fails when a chat's messages arrive after the chat itself (it used to open empty, then fade its rows in).

Reads the recordings of Tools/screens/chat-open.txt. In each, the composer settles when the push ends; the messages
must be in their final place by then. Usage: python3 check_chat_open.py <folder of .mp4>
"""
import sys
from pathlib import Path

import cv2
import numpy as np

# The recordings of chats whose messages are at hand the moment they open. (A short sample chat is "Working", so its
# picture never holds still, and the late one is meant to fill in after the push.)
CHECKED = ["chat-open-open-long", "chat-open-open-cached"]
ALLOWED_SECONDS = 0.15


def settled_at(frames, times, top, bottom):
    """The time from which the band between `top` and `bottom` (shares of the height) looks as it does at the end."""
    height = frames[0].shape[0]
    cut = slice(int(height * top), int(height * bottom))
    final = frames[-1][cut]
    at = times[-1]
    for frame, time in zip(reversed(frames), reversed(times)):
        if float(np.abs(frame[cut] - final).mean()) > 0.6:
            break
        at = time
    return at


failed = []
for name in CHECKED:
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
    composer = settled_at(frames, times, 0.89, 0.97)
    messages = settled_at(frames, times, 0.16, 0.86)
    late = messages - composer
    print(f"{name}: composer in place at {composer:.2f} s, messages at {messages:.2f} s ({late:+.2f} s)")
    if late > ALLOWED_SECONDS:
        failed.append(f"{name}: messages settled {late:.2f} s after the chat")
if failed:
    sys.exit("; ".join(failed))
