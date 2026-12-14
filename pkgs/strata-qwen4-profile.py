"""Write the neutral expert-cache profile (STRP v1) for Qwen4-35B-A3B.

40 layers x 256 experts, ranked expert-major. The engine's --spec and
expert-cache checks require a profile of the compiled shape; the profile
shipped in strata-control data/ is 48 x 512 (Qwen3.8-Flash-Next), so it
cannot be used for Qwen4. Copied from Strata's
terminal/tools/qwen4_neutral_profile.py.

Usage: qwen4-profile.py OUT.bin
"""

import struct
import sys

NL, NE = 40, 256
ranked = [(l, e) for e in range(NE) for l in range(NL)]
table = [[-1] * NE for _ in range(NL)]
for slot, (l, e) in enumerate(ranked):
    table[l][e] = slot
with open(sys.argv[1], "wb") as f:
    f.write(b"STRP" + struct.pack("<5I", 1, NL, NE, len(ranked), len(ranked)))
    for l, e in ranked:
        f.write(struct.pack("<HH", l, e))
    for l in range(NL):
        f.write(struct.pack("<%di" % NE, *table[l]))
print("wrote %s: %d ranked pairs" % (sys.argv[1], len(ranked)))
