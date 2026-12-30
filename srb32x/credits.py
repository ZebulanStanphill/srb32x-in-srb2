"""Compose the v0.2a staff cards with the cartridge's own type and portraits."""
from functools import lru_cache

from .art import bitmap, png

# The card text and layout are part of the 32X executable (f_main.c),
# outside the WAD. SRB2 supplies its own separate credits at runtime.
STAFF = (
    ("C_SAXMAN", "PROGRAMMING", "Saxman", "MegaDrive & 32X\nAssembly\nAdditional programming\nTools",
     "rumble.com/user\n/ymtx81z"),
    ("C_SSN", "PROGRAMMING", "SSNTails", "Project Lead\nGameplay\nEngine Enhancements\nAdditional Art",
     "x.com/@SSNTails\nyoutube.com\n/@ssntails"),
    ("C_VIC", "SPECIAL THANKS", "Viciious", "Doom 32X:\nResurrection\nDoom CD32X:\nFusion",
     "x.com/vluchitz"),
    ("C_THANKS", "SPECIAL THANKS", "", "Mittens\n\nChilly Willy\n\nTmEE\n\nJames Groth", ""),
    ("C_STJR", "BASED ON THE WORK BY", "Sonic Team Jr.", "www.srb2.org",
     "Shout-outs to:\nAlice Alacroix\nMotor Roach\nNev3r\nGuyWithThePie\nToaster\nAnd so many more!"),
)


def cards(lookup, files, palette):
    data = lookup["COLORMAP"].read()

    def colors(row):
        # SH-2 signed texels select 16-bit entries, low byte first in the image.
        return bytes(data[row*512 + 2*(i ^ 128) + 1] for i in range(256))

    yellow = colors(18)

    @lru_cache(None)
    def graphic(key):
        return bitmap(lookup, key)

    def blank():
        return [bytearray([31])*320 for _ in range(224)]

    def draw(key, x, y, tint=None):
        for j, row in enumerate(graphic(key), y):
            for i, pixel in enumerate(row, x):
                if pixel:
                    page[j][i] = tint[pixel] if tint else pixel

    def text(x, y, string, center=False, large=False, tint=None):
        font, height = ("CRFNT", 16) if large else ("STCFN", 8)
        for line in string.split("\n"):
            glyphs = [font+f"{ord(c):03}" if c != " " else None for c in line]
            widths = [len(graphic(g)[0]) if g else height//2 for g in glyphs]
            cursor = x-sum(widths)//2 if center else x
            for key, width in zip(glyphs, widths):
                if key:
                    draw(key, cursor, y+height-len(graphic(key)), tint)
                cursor += width
            y += height

    def save(index):
        # Center the 224-line image inside SRB2's 200-line HUD.
        files[f"Graphics/X32CR{index}.png"] = png(page[12:212], palette)

    page = blank()
    for y, heading in zip((80, 104, 128), ("SONIC ROBO BLAST", "32X", "STAFF")):
        text(160, y, heading, True, True)
    save(1)

    page = blank()
    text(160, 32, "TRACKING", True, True)
    for i in range(7):
        draw(f"C_TRACK{i+1}", 24+48*(i % 3 if i < 6 else 1), 64+48*(i//3))
    text(168, 64, "Cryptik\n\nWessquiid\n\nNerreave\n\nNotQuiteHere\n\nJohn Tay\n\nJustKam\n\nMattM4nia")
    save(2)

    for i, (picture, heading, name, roles, links) in enumerate(STAFF, 3):
        page = blank()
        text(160, 32, heading, True, True)
        draw(picture, 32, 64)
        text(80, 164, name, True)
        text(144, 64, roles)
        text(144, 112, links)
        save(i)

    # The port and additional-music credits come after the staff and before the emerald results.
    page = blank()
    text(160, 50, "SRB32X PORTED", True, True)
    text(160, 72, "TO SRB2 BY", True, True)
    text(160, 106, "Zebulan Stanphill", True, tint=yellow)
    text(160, 130, "(via many prompts to", True)
    text(160, 142, "Claude, Codex, and Gemini)", True)
    text(160, 166, "https://zebulan.com", True)
    save(8)

    page = blank()
    text(160, 20, "ADDITIONAL 32X", True, True)
    text(160, 39, "TRACK ARRANGEMENTS", True, True)
    text(160, 63, 'Character Select ("Get ready!")', True)
    text(160, 73, "Record Attack", True)
    text(160, 83, "NiGHTS Mode", True)
    text(160, 93, "Marathon Run", True)
    text(160, 103, 'Continue ("Continue?")', True)
    text(160, 123, "Conducted by", True)
    text(160, 133, "Zebulan Stanphill", True, tint=yellow)
    text(160, 154, "Performed by", True)
    text(160, 164, "Codex (GPT-6.3-Astra)", True, tint=yellow)
    text(160, 174, "Gemini (Gemini-4-Neon)", True, tint=yellow)
    save(9)

    page = blank()
    text(160, 28, "ADDITIONAL ARTWORK", True, True)
    text(160, 56, "32X Sonic Character Select portrait", True)
    text(160, 67, "(AI-generated)", True)
    text(160, 88, "Directed by", True)
    text(160, 99, "Zebulan Stanphill", True, tint=yellow)
    text(160, 120, "Generated and reviewed with", True)
    text(160, 131, "Gemini (Nano Banana, Gemini-4-Neon)", True, tint=yellow)
    text(160, 142, "Codex (GPT-6.3-Astra)", True, tint=yellow)
    text(160, 164, "Pose inspired by Mark Hughes", True)
    text(160, 175, "(Sonic Origins Plus Mega Drive art)", True)
    save(10)

    for i, heading in enumerate(("TRY AGAIN", "GOT THEM ALL"), 11):
        page = blank()
        text(160, 32, heading, True, True)
        text(160, 124, "THANKS FOR PLAYING!", True, tint=yellow)
        text(160, 142, "Stay tuned for the full version!", True, tint=yellow)
        text(160, 160, "youtube.com/@ssntails", True)
        save(i)

    for i in range(1, 7):
        for frame, light in enumerate((11, 0, 3)):
            shade = colors(light)
            rows = [bytes(shade[c] if c else 0 for c in row) for row in graphic(f"CHAOS{i}")]
            files[f"Graphics/X32E{i}{frame}.png"] = png(rows, palette, transparent=True)

    # st_main.c draws these with the same menu font, with fixed 8-pixel
    # advances even for narrow glyphs. Keep the six messages self-contained.
    messages = ("You again!", "Are you responsible...", "...for this pixellated mess!?",
                "Take a hike!", "In a forest.", "Go away! Dave's not here. *B^D")
    for index, message in enumerate(messages, 1):
        width = sum(4 if c == " " else 8 for c in message)
        page = [bytearray(width) for _ in range(8)]
        x = 0
        for c in message:
            if c != " ":
                draw(f"STCFN{ord(c):03}", x, 0)
            x += 4 if c == " " else 8
        files[f"Graphics/X32MSG{index}.png"] = png(page, palette, transparent=True)
