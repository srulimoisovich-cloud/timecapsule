"""make_payload.py out.json file1 [file2 ...] : base64 frames -> invoke payload"""
import base64, json, os, sys
out, files = sys.argv[1], sys.argv[2:]
frames = [{"name": os.path.basename(f), "b64": base64.b64encode(open(f, "rb").read()).decode()} for f in files]
json.dump({"frames": frames}, open(out, "w"))
print(f"{out}: {len(frames)} frames, {os.path.getsize(out)/1e6:.2f} MB")
