import os
import glob
import requests
import json

test_dir = r"c:\Users\RYZEN\Downloads\driving_buddy-master\Test_audio"
files = glob.glob(os.path.join(test_dir, "*.ogg"))
files.sort()

url = "https://allengt-driving-buddy.hf.space/stt"

print(f"Total audio files: {len(files)}")

results = []

for f in files:
    filename = os.path.basename(f)
    try:
        with open(f, "rb") as audio_file:
            # test with mode='wake' and hint='Jane' or 'Furina' or 'John'
            response = requests.post(
                url,
                files={"file": (filename, audio_file, "audio/ogg")},
                data={"mode": "wake", "hint": "Jane, Furina, John, Rina", "lang": "id"},
                timeout=15
            )
            if response.status_code == 200:
                res_json = response.json()
                text = res_json.get("text", "")
                results.append((filename, text, "OK"))
                print(f"[{filename}] -> '{text}'")
            else:
                results.append((filename, f"HTTP {response.status_code}: {response.text}", "ERR"))
                print(f"[{filename}] -> Error {response.status_code}")
    except Exception as e:
        results.append((filename, str(e), "ERR"))
        print(f"[{filename}] -> Exception: {e}")

with open(r"c:\Users\RYZEN\Downloads\driving_buddy-master\Test_audio\test_results.json", "w", encoding="utf-8") as out:
    json.dump(results, out, indent=2, ensure_ascii=False)
