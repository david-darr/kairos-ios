"""Counts how often the figure hops in the compact Dynamic Island, from a recording of the simulator (iPhone 17 Pro).

figure_moves.py <film> <at least> [<at most>]
A hop is its light body going up by a pixel and a half at least, while the island stays where it is, and coming back.
Eyes that look around, a new expression and an island that grows are no hops. Exits with 1 when the count is wrong.
"""
import sys

import cv2
import numpy as np

LEFT, TOP, WIDTH, HEIGHT = 255, 30, 156, 132


def body_top(frame):
    part = frame[TOP:TOP + HEIGHT, LEFT:LEFT + WIDTH].astype(int)
    light = (part.min(2) > 165) & (np.ptp(part, axis=2) < 45)
    # Only what lies inside the black island: the wallpaper around it may be light too.
    rows = np.nonzero(light[:100].sum(1) > 12)[0]
    dark = (part.max(2) < 12).mean()
    if len(rows) == 0 or dark < 0.3 or rows[0] < 8:
        return None
    if not 30 <= rows[-1] - rows[0] <= 80:
        return None
    return int(rows[0])


def tops(film):
    video = cv2.VideoCapture(film)
    found = []
    while True:
        there, frame = video.read()
        if not there:
            return found
        found.append((video.get(cv2.CAP_PROP_POS_MSEC) / 1000, body_top(frame)))


def own(found):
    """Without the figure an earlier check left behind: what comes after the app itself was last in front (3 s without an island)."""
    start, gone = 0, None
    for index, (at, top) in enumerate(found):
        if top is None:
            gone = at if gone is None else gone
        else:
            if gone is not None and at - gone >= 3:
                start = index
            gone = None
    return found[start:]


def hops(found):
    seen = [top for _, top in found if top is not None]
    if not seen:
        return None
    rest = int(np.median(seen))
    count, up, last, since = [], False, None, None
    for at, top in found:
        if top is None:
            up, last, since = False, None, None
            continue
        # The island opens with a swing of its own.
        since = at if since is None else since
        if at - since < 1.5:
            continue
        if not up and last is not None and abs(last - rest) <= 2 and top <= rest - 3:
            up = True
        elif up and abs(top - rest) <= 2:
            up = False
            # Two hops in a row are one move.
            if not count or at - count[-1] > 1.2:
                count.append(at)
        last = top
    return count


if __name__ == "__main__":
    film, least = sys.argv[1], int(sys.argv[2])
    most = int(sys.argv[3]) if len(sys.argv) > 3 else 99
    count = hops(own(tops(film)))
    if count is None:
        sys.exit("The figure was not found in the island")
    print(f"MEASURED hops: {len(count)}, at " + ", ".join(f"{at:.1f}" for at in count))
    if not least <= len(count) <= most:
        sys.exit(f"{len(count)} hops, expected {least} to {most}")
