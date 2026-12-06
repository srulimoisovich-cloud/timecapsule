"""show.py out.json : short table from the function answer"""
import json, sys
d = json.load(open(sys.argv[1]))
if "errorMessage" in d:
    print("function error:", d["errorType"]); sys.exit()
print(f"best: {d['best']}")
for i, r in enumerate(d["ranking"], 1):
    print(f"{i}. {r['name']:<17} score={r['score']:<5} sharp={r['sharpness']:<5} bright={r['brightness']:<5} smile={r['smile']!s:<5} eyes={r['eyes_open']}")
for s in d["skipped"]:
    print(f"-  {s['name']:<17} skipped: {s['reason']}")
for e in d["errors"]:
    print(f"!  {e['name']:<17} {e['error']}: {e['message'][:70]}")
