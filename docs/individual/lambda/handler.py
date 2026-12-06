"""ind-cover-pick: ranks a series of frames for a capsule cover.
Input : {"frames": [{"name": "frame1.jpg", "b64": "..."}, ...]}
Output: {"best": name|None, "ranking": [...], "skipped": [...], "errors": [...]}
The role has no S3 access: the images arrive inside the invoke payload.
"""
import base64
import boto3
from botocore.exceptions import ClientError

rek = boto3.client("rekognition")


def score(face):
    q = face["Quality"]
    sharp, bright = q["Sharpness"], q["Brightness"]
    smile = face["Smile"]["Confidence"] if face["Smile"]["Value"] else 0.0
    eyes = face["EyesOpen"]["Confidence"] if face["EyesOpen"]["Value"] else 0.0
    # brightness: best around 55-65, penalty away from it
    bright_ok = max(0.0, 100 - abs(bright - 60) * 2)
    return round(0.40 * sharp + 0.15 * bright_ok + 0.25 * eyes + 0.20 * smile, 1)


def handler(event, context):
    ranking, skipped, errors = [], [], []
    for f in event.get("frames", []):
        name = f.get("name", "?")
        try:
            data = base64.b64decode(f["b64"])
            res = rek.detect_faces(Image={"Bytes": data}, Attributes=["ALL"])
        except ClientError as e:
            errors.append({"name": name, "error": e.response["Error"]["Code"],
                           "message": e.response["Error"]["Message"][:160]})
            continue
        faces = res["FaceDetails"]
        if not faces:
            skipped.append({"name": name, "reason": "no face"})
            continue
        # the largest face in the frame counts as the subject
        face = max(faces, key=lambda x: x["BoundingBox"]["Width"] * x["BoundingBox"]["Height"])
        q = face["Quality"]
        ranking.append({
            "name": name,
            "score": score(face),
            "sharpness": round(q["Sharpness"], 1),
            "brightness": round(q["Brightness"], 1),
            "smile": face["Smile"]["Value"],
            "eyes_open": face["EyesOpen"]["Value"],
            "faces": len(faces),
        })
    ranking.sort(key=lambda r: r["score"], reverse=True)
    return {"best": ranking[0]["name"] if ranking else None,
            "ranking": ranking, "skipped": skipped, "errors": errors}
