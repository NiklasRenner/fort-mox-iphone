"""Says what the signing key can see at Apple, without printing device ids. Needs PyJWT and cryptography."""
import json
import os
import time
import urllib.error
import urllib.request

import jwt

now = int(time.time())
token = jwt.encode({"iss": os.environ["ISSUER"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
                   os.environ["KEY"], algorithm="ES256", headers={"kid": os.environ["KEY_ID"]})


def ask(path):
    request = urllib.request.Request("https://api.appstoreconnect.apple.com/v1/" + path, headers={"Authorization": "Bearer " + token})
    try:
        return json.load(urllib.request.urlopen(request))["data"]
    except urllib.error.HTTPError as e:
        print(path, "refused:", e.code, [x.get("detail") for x in json.load(e)["errors"]])
        return []


for d in (devices := ask("devices?limit=200")):
    a = d["attributes"]
    print("Device:", a["platform"], a["deviceClass"], a["model"], a["status"], "added", a["addedDate"])
print(len(devices), "devices")
for app in ask("apps?limit=200"):
    print("App:", app["attributes"]["bundleId"])
    for b in ask(f"builds?filter[app]={app['id']}&sort=-uploadedDate&limit=5"):
        detail = ask(f"builds/{b['id']}/buildBetaDetail")
        print("  Build", b["attributes"]["version"], b["attributes"]["processingState"], detail and detail["attributes"]["internalBuildState"])
    for g in ask(f"apps/{app['id']}/betaGroups"):
        a = g["attributes"]
        print("  Group: internal", a["isInternalGroup"], "all builds", a["hasAccessToAllBuilds"], "testers", len(ask(f"betaGroups/{g['id']}/betaTesters")))
print("App ids:", [b["attributes"]["identifier"] for b in ask("bundleIds?limit=200")])
print("Certificates:", [c["attributes"]["certificateType"] for c in ask("certificates?limit=200")])
