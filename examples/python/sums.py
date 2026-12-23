#!/usr/bin/env python3
"""Has Calculator work out 7 × 6 while you do something else.

    COMPUTER_USE_LIBRARY=dist/libcomputer_use.dylib python3 examples/python/sums.py
"""

import computer_use

with computer_use.Session("Sums") as mac:
    mac.call("open", app="Calculator")
    mac.call("act", steps=[{"do": "press", "key": "Escape"}, {"do": "type", "text": "7*6="}])
    print(mac.call("view", read=True).text)
