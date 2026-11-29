import wave
import os
import subprocess
import math

files = [
    r"C:\Users\RYZEN\.gemini\antigravity\brain\aec39456-f789-4fda-b673-9ece412a09ff\.user_uploaded\uploaded_media_0_1795933973762.ogg",
    r"C:\Users\RYZEN\.gemini\antigravity\brain\aec39456-f789-4fda-b673-9ece412a09ff\.user_uploaded\uploaded_media_1_1795933973762.ogg",
    r"C:\Users\RYZEN\.gemini\antigravity\brain\aec39456-f789-4fda-b673-9ece412a09ff\.user_uploaded\uploaded_media_2_1795933973762.ogg",
    r"C:\Users\RYZEN\.gemini\antigravity\brain\aec39456-f789-4fda-b673-9ece412a09ff\.user_uploaded\uploaded_media_3_1795933973762.ogg",
]

# Convert ogg to wav using ffmpeg if available or analyze directly
# Let's see if ffmpeg exists
print("Checking ffmpeg / analyzing amplitudes...")
for i, f in enumerate(files):
    wav_path = f.replace(".ogg", ".wav")
    cmd = f'ffmpeg -y -i "{f}" "{wav_path}"'
    subprocess.run(cmd, shell=True, capture_output=True)
    if os.path.exists(wav_path):
        with wave.open(wav_path, "rb") as wf:
            frames = wf.readframes(wf.getnframes())
            import struct
            # 16-bit PCM
            samples = struct.unpack(f"{len(frames)//2}h", frames)
            max_amp = max(abs(s) for s in samples) if samples else 0
            # convert to dBFS
            db = 20 * math.log10(max_amp / 32767.0) if max_amp > 0 else -100
            print(f"File {i}: max_sample={max_amp}, Peak dBFS={db:.2f} dB")
