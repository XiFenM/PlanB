"""Read the Vue-store progress JSON from stdin; print `n more idx`.

Input shape:  {"n": <int>, "more": <bool>, "idx": <int>}
Output line:  "<n> <1|0> <idx>"
"""
import json
import sys

d = json.load(sys.stdin)
print(d["n"], "1" if d["more"] else "0", d["idx"])
