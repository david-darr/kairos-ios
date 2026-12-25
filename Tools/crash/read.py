"""Crash reports that testers shared from TestFlight, read only. The log of this repo is public: it prints the build, the kind of
crash and code locations, never a person, a device, a comment or any text of the app."""
import json, os, re, sys, time, urllib.error, urllib.request
import jwt

BASE = "https://api.appstoreconnect.apple.com"
token = jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": int(time.time()), "exp": int(time.time()) + 900, "aud": "appstoreconnect-v1"},
                   os.environ["ASC_KEY_P8"], algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"]})


def get(path):
    request = urllib.request.Request(BASE + path, headers={"Authorization": "Bearer " + token})
    try:
        with urllib.request.urlopen(request, timeout=60) as answer:
            return json.load(answer)
    except urllib.error.HTTPError as error:
        codes = [one.get("code") for one in json.loads(error.read() or b"{}").get("errors", [])]
        print("refused:", re.sub(r"[0-9a-f-]{20,}|\d{6,}", "<id>", path.split("?")[0]), error.code, codes)
        return None


apps = get("/v1/apps?filter[bundleId]=" + sys.argv[1] + "&fields[apps]=bundleId")
if not apps or not apps["data"]:
    sys.exit("The key does not read the app.")
app = apps["data"][0]["id"]
for one in (get(f"/v1/builds?filter[app]={app}&sort=-uploadedDate&limit=3&include=buildBetaDetail&fields[builds]=version,processingState,uploadedDate,buildBetaDetail&fields[buildBetaDetails]=internalBuildState") or {}).get("data", []):
    detail = get(f"/v1/builds/{one['id']}/buildBetaDetail?fields[buildBetaDetails]=internalBuildState") or {}
    facts = one["attributes"]
    print("build", facts.get("version"), facts.get("processingState"), "uploaded", (facts.get("uploadedDate") or "")[:16], "testers:", ((detail.get("data") or {}).get("attributes") or {}).get("internalBuildState"))
found = get(f"/v1/apps/{app}/betaFeedbackCrashSubmissions?limit=50&sort=-createdDate&fields[betaFeedbackCrashSubmissions]=createdDate,build&include=build&fields[builds]=version")
if found is None:
    sys.exit("The key does not read crash reports.")
builds = {one["id"]: one["attributes"].get("version") for one in found.get("included", []) if one["type"] == "builds"}
print("crash reports shared:", len(found["data"]))

HEAD = re.compile(r"^(Exception Type|Exception Codes|Exception Subtype|Termination Reason|Triggered by Thread):")
FRAME = re.compile(r"^\d+\s+(\S+)\s+0x[0-9a-f]+\s+(.*)$")
for one in found["data"][:12]:
    build = ((one.get("relationships", {}).get("build") or {}).get("data") or {}).get("id")
    print("\n==", one["attributes"]["createdDate"][:16], "build", builds.get(build, "?"))
    log = get(f"/v1/betaFeedbackCrashSubmissions/{one['id']}/crashLog")
    text = ((log or {}).get("data") or {}).get("attributes", {}).get("logText") or ""
    crashed, shown = False, 0
    for line in text.splitlines():
        if HEAD.match(line):
            print("  ", line[:160])
        if re.match(r"^Thread \d+.*Crashed", line):
            crashed = True
            continue
        if crashed:
            frame = FRAME.match(line)
            if not frame or shown >= 45:
                crashed = False
                continue
            shown += 1
            print("    ", frame.group(1), re.sub(r"0x[0-9a-f]+ \+ ", "+", frame.group(2))[:170])
