"""Re-cut the comparison strips into small labelled grids that are easy to inspect."""

import sys

import cv2
import numpy as np

src = sys.argv[1]
names = sys.argv[2].split(",")
pick = [int(i) for i in sys.argv[3].split(",")]
out = sys.argv[4]
img = cv2.imread(src)
n = len(names)
w = img.shape[1] // n
tiles = []
for i in pick:
    t = img[:, i * w : (i + 1) * w].copy()
    t = cv2.resize(t, (t.shape[1] // 2, t.shape[0] // 2), interpolation=cv2.INTER_NEAREST)  # undo the x2
    cv2.rectangle(t, (0, 0), (t.shape[1], 18), (0, 0, 0), -1)
    cv2.putText(t, names[i], (3, 13), cv2.FONT_HERSHEY_SIMPLEX, 0.4, (255, 255, 255), 1)
    tiles.append(t)
cols = 3
rows = [np.concatenate(tiles[r : r + cols] + [np.zeros_like(tiles[0])] * (cols - len(tiles[r : r + cols])), axis=1)
        for r in range(0, len(tiles), cols)]  # fmt: skip
cv2.imwrite(out, np.concatenate(rows, axis=0))
