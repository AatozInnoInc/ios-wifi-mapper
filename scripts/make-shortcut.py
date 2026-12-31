#!/usr/bin/env python3
"""make-shortcut.py <output.shortcut> [team]: writes the Glowfield Signal shortcut and has Apple sign it, so anyone can
add it with one tap. Needs a Mac signed in to iCloud; `shortcuts sign` sends the file to Apple. It then opens the signed
file and checks that it holds these exact steps: two signings at once have been seen to swap their files.

It starts when Glowfield opens (iOS 27 keeps the automation inside the shortcut), then loops: read the Wi-Fi details,
hand them to Glowfield, and wait the number of seconds it answers with. It stops once Glowfield answers with nothing, which
it does when it's no longer on screen.
"""
import os
import plistlib
import subprocess
import sys
import tempfile
import uuid

BUNDLE = "com.aatozinnovations.com.glowfield"
FIELDS = ["RSSI", "Noise", "Channel Number", "TX Rate", "RX Rate", "Wi-Fi Standard", "BSSID", "Name"]
# The loop takes a second or more each time, so this is hours. It ends long before, when the app closes.
ROUNDS = 20000


def ident(name):
    """The same IDs every time, so making the file again only changes what really changed."""
    return str(uuid.uuid5(uuid.NAMESPACE_DNS, f"{BUNDLE}/{name}")).upper()


def action(name, **parameters):
    return {"WFWorkflowActionIdentifier": name, "WFWorkflowActionParameters": parameters}


def output(of, name):
    return {"OutputUUID": ident(of), "Type": "ActionOutput", "OutputName": name}


def number(of, name):
    return {"Value": output(of, name), "WFSerializationType": "WFTextTokenAttachment"}


def details():
    """"RSSI: <reading>" and so on, one per line, with each reading filled in when it runs."""
    text, places = "", {}
    for f in FIELDS:
        text += ("\n" if text else "") + f"{f}: "
        places[f"{{{len(text)}, 1}}"] = output(f, "Network Details")
        text += "\ufffc"
    return {"Value": {"string": text, "attachmentsByRange": places}, "WFSerializationType": "WFTextTokenString"}


def workflow(team):
    app = {"BundleIdentifier": BUNDLE, "Name": "Glowfield", "TeamIdentifier": team}
    loop, check = {"GroupingIdentifier": ident("loop")}, {"GroupingIdentifier": ident("check")}
    answer = number("send", "Send Wi-Fi Signal")
    run = {"Value": {"string": "\ufffc", "attachmentsByRange": {"{0, 1}": output("run", "Random Number")}}, "WFSerializationType": "WFTextTokenString"}
    return {
        "WFWorkflowTriggers": [{
            "WFTriggerIdentifier": "WFAppInFocusTrigger",
            "WFTriggerSerializedParameters": {"WFSelectedApps": app},
            "WFTriggerUUID": ident("opened"),
        }],
        "WFWorkflowActions": [
            # So Glowfield can tell this run from the one it replaces.
            action("is.workflow.actions.number.random", WFRandomNumberMinimum="1", WFRandomNumberMaximum="999999999", UUID=ident("run")),
            action("is.workflow.actions.repeat.count", WFRepeatCount=ROUNDS, WFControlFlowMode=0, **loop),
            *[action("is.workflow.actions.getwifi", WFWiFiDetail=f, UUID=ident(f)) for f in FIELDS],
            action(f"{BUNDLE}.SendWiFiSignalIntent", UUID=ident("send"), details=details(), run=run,
                   AppIntentDescriptor={**app, "AppIntentIdentifier": "SendWiFiSignalIntent"}),
            # 101: "does not have any value".
            action("is.workflow.actions.conditional", WFControlFlowMode=0, WFCondition=101,
                   WFInput={"Type": "Variable", "Variable": answer}, **check),
            action("is.workflow.actions.exit"),
            action("is.workflow.actions.conditional", WFControlFlowMode=2, **check),
            action("is.workflow.actions.delay", WFDelayTime=answer),
            action("is.workflow.actions.repeat.count", WFControlFlowMode=2, **loop),
        ],
        "WFWorkflowIcon": {"WFWorkflowIconStartColor": 463140863, "WFWorkflowIconGlyphNumber": 59771},
        "WFWorkflowClientVersion": "2700.0.4",
        "WFWorkflowMinimumClientVersion": 900,
        "WFWorkflowMinimumClientVersionString": "900",
        "WFWorkflowImportQuestions": [],
        "WFWorkflowTypes": [],
        "WFWorkflowInputContentItemClasses": [],
        "WFWorkflowHasShortcutInputVariables": False,
    }


def steps(signed, folder):
    """The actions and triggers inside a signed shortcut: a signed Apple archive that carries its own certificate."""
    with open(signed, "rb") as f:
        head = f.read(12)
        about = plistlib.loads(f.read(int.from_bytes(head[8:12], "little")))
    key, archive, inside = f"{folder}/key.pem", f"{folder}/signed.aar", f"{folder}/inside"
    with open(key, "wb") as f:
        f.write(subprocess.run(["openssl", "x509", "-inform", "DER", "-pubkey", "-noout"],
                               input=about["SigningCertificateChain"][0], capture_output=True, check=True).stdout)
    subprocess.run(["aea", "decrypt", "-i", signed, "-o", archive, "-sign-pub", key], check=True)
    os.mkdir(inside)
    subprocess.run(["aa", "extract", "-i", archive, "-d", inside], check=True)
    with open(f"{inside}/Shortcut.wflow", "rb") as f:
        found = plistlib.load(f)
    return found["WFWorkflowActions"], found["WFWorkflowTriggers"]


if __name__ == "__main__":
    out, team = sys.argv[1], (sys.argv[2] if len(sys.argv) > 2 else "KLZJM4HJLT")
    with tempfile.TemporaryDirectory() as folder:
        unsigned = f"{folder}/unsigned.shortcut"
        with open(unsigned, "wb") as f:
            plistlib.dump(workflow(team), f, fmt=plistlib.FMT_BINARY)
        subprocess.run(["shortcuts", "sign", "--mode", "anyone", "--input", unsigned, "--output", f"{folder}/signed.shortcut"], check=True)
        wanted = workflow(team)
        if steps(f"{folder}/signed.shortcut", folder) != (wanted["WFWorkflowActions"], wanted["WFWorkflowTriggers"]):
            sys.exit("The signed file doesn't hold these steps, so it wasn't saved. Try again.")
        with open(f"{folder}/signed.shortcut", "rb") as f, open(out, "wb") as saved:
            saved.write(f.read())
