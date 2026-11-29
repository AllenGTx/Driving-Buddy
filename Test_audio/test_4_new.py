import os
import requests
import json

files = [
    r"C:\Users\RYZEN\.gemini\antigravity\brain\aec39456-f789-4fda-b673-9ece412a09ff\.user_uploaded\uploaded_media_0_1795933973762.ogg",
    r"C:\Users\RYZEN\.gemini\antigravity\brain\aec39456-f789-4fda-b673-9ece412a09ff\.user_uploaded\uploaded_media_1_1795933973762.ogg",
    r"C:\Users\RYZEN\.gemini\antigravity\brain\aec39456-f789-4fda-b673-9ece412a09ff\.user_uploaded\uploaded_media_2_1795933973762.ogg",
    r"C:\Users\RYZEN\.gemini\antigravity\brain\aec39456-f789-4fda-b673-9ece412a09ff\.user_uploaded\uploaded_media_3_1795933973762.ogg",
]

url = "https://allengt-driving-buddy.hf.space/stt"

print("--- TESTING 4 NEW AUDIO FILES ---")
for i, f in enumerate(files):
    fname = os.path.basename(f)
    try:
        with open(f, "rb") as audio:
            res = requests.post(
                url,
                files={"file": (fname, audio, "audio/ogg")},
                data={"mode": "wake", "hint": "Rina, Furina, Jane, John", "lang": "id"},
                timeout=15
            )
            if res.status_code == 200:
                text = res.json().get("text", "")
                print(f"File {i} ({fname}): '{text}'")
            else:
                print(f"File {i} ({fname}): Error {res.status_code} - {res.text}")
    except Exception as e:
        print(f"File {i} ({fname}): Exception {e}")
