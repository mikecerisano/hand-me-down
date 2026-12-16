"""Check the records from the lab without launching an app or viewing any originals."""
from pathlib import Path
import base64, json, hashlib
root = Path(__file__).resolve().parent / "Checks"
def records(name):
    return {r["id"]:r for r in json.loads((root / (name+".json")).read_text())}
before, after = records("phone-shelf"), records("phone-twice")
assert before.keys() < after.keys() and len(after) == len(before)+1
assert after.keys() == records("phone-remove").keys() == records("phone-viewer").keys()
for name in ("phone-viewer", "duo-viewer"):
    rows = records(name)
    report = (root/(name+".stderr")).read_text()
    assert "AUDIT complete" in report and "AUDIT failed" not in report
    for uid, r in rows.items():
        raw=base64.b64decode(r["workshopData"],validate=True)
        recipe=json.loads(raw)
        assert r["lookID"] == r["cameraID"] == "workshop."+hashlib.sha256(raw).hexdigest()
        if name=="phone-viewer":
            assert all(table[uid]["workshopData"]==r["workshopData"] for table in [after,records("phone-remove")])
        assert any(line.startswith("AUDIT "+uid+" ") and "peak 0 changed 0 jpeg " in line for line in report.splitlines())
        print(name, recipe["name"],recipe["frame"],"recipe digest and render passed", "number pending" if r.get('numberPending') else "numbered")
print("One new print for two immediate shutter events. All records retained after removal and relaunch.")
