"""Puts "What to Test" on one build that is already in TestFlight, and reads it back. It writes that one text and nothing else:
no group, no review, nothing of the App Store. Usage: text.py <bundle id> <build number> <file>"""
import json, os, sys, time, urllib.error, urllib.request
import jwt

BASE = "https://api.appstoreconnect.apple.com"
bundle, number, words = sys.argv[1], sys.argv[2], open(sys.argv[3], encoding="utf-8").read().strip()
if not 20 < len(words) <= 4000:
    sys.exit("The text is empty or too long.")


def ask(method, path, body=None):
    now = int(time.time())
    token = jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
                       os.environ["ASC_KEY_P8"], algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"]})
    request = urllib.request.Request(BASE + path, method=method, data=json.dumps(body).encode() if body else None,
                                     headers={"Authorization": "Bearer " + token, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=60) as answer:
            return json.load(answer)
    except urllib.error.HTTPError as error:
        codes = [one.get("code") for one in json.loads(error.read() or b"{}").get("errors", [])]
        sys.exit(f"Apple refused {method}: {error.code} {codes}")


apps = ask("GET", "/v1/apps?fields[apps]=bundleId&filter[bundleId]=" + bundle)["data"]
app = next((one["id"] for one in apps if one["attributes"]["bundleId"] == bundle), None) or sys.exit("The key does not read the app.")
for _ in range(45):
    found = ask("GET", f"/v1/builds?filter[app]={app}&filter[version]={number}&fields[builds]=version,processingState,uploadedDate")["data"]
    state = found[0]["attributes"]["processingState"] if found else "not there yet"
    print(time.strftime("%H:%M:%S"), "build", number, state, flush=True)
    if state in ("VALID", "FAILED", "INVALID"):
        break
    time.sleep(60)
if len(found) != 1 or state != "VALID":
    sys.exit("The build is not ready: nothing was written.")
build = found[0]["id"]

texts = ask("GET", f"/v1/builds/{build}/betaBuildLocalizations?fields[betaBuildLocalizations]=locale,whatsNew")["data"]
mine = next((one for one in texts if one["attributes"]["locale"] == "en-US"), None)
if mine and (mine["attributes"].get("whatsNew") or "").strip() not in ("", words):
    sys.exit("This build already has another text: nothing was written.")
if mine:
    ask("PATCH", f"/v1/betaBuildLocalizations/{mine['id']}",
        {"data": {"type": "betaBuildLocalizations", "id": mine["id"], "attributes": {"whatsNew": words}}})
else:
    ask("POST", "/v1/betaBuildLocalizations",
        {"data": {"type": "betaBuildLocalizations", "attributes": {"locale": "en-US", "whatsNew": words},
                  "relationships": {"build": {"data": {"type": "builds", "id": build}}}}})
texts = ask("GET", f"/v1/builds/{build}/betaBuildLocalizations?fields[betaBuildLocalizations]=locale,whatsNew")["data"]
same = any((one["attributes"].get("whatsNew") or "").strip() == words for one in texts)
detail = ask("GET", f"/v1/builds/{build}/buildBetaDetail?fields[buildBetaDetails]=internalBuildState")["data"]["attributes"]
print("build", number, state, "testers:", detail.get("internalBuildState"), "text:", "as written" if same else "DIFFERENT")
sys.exit(0 if same else "The text at Apple is not the one that was sent.")
