// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2: Mod Center data. PSP cheats (CWCheat .ini files, read by PPSSPP) and PSP texture packs.
// Play! (PS2) has no cheat or texture-pack support in its libretro core, so PS2 has none here.
#pragma once

#include <string>
#include <vector>

namespace maxps2 {

// PPSSPP names cheat files and texture folders after the disc ID without the dash: "ULUS10041".
std::string PspGameId(const std::string &serial);
// pspSaveDir is the folder Maxps2 gives PPSSPP as its memory stick (saved-data/PSP).
std::string PspCheatFile(const std::string &pspSaveDir, const std::string &gameId);
std::string PspTextureDir(const std::string &pspSaveDir, const std::string &gameId);
// A texture pack folder has a textures.ini somewhere at its top (or one folder down, as zips often have).
bool HasTexturePack(const std::string &textureDir);

struct Cheat {
	std::string name;
	bool enabled = false;
	std::vector<std::string> lines; // "_L 0x20012345 0x00000063" and comments, as written
};
struct CheatFile {
	std::vector<std::string> header; // _S and _G lines, comments before the first cheat
	std::vector<Cheat> cheats;
};
CheatFile ParseCheatFile(const std::string &text);
std::string FormatCheatFile(const CheatFile &f);
// Turns codes the user pasted ("0x20012345 0x00000063" per line, with or without "_L ") into a cheat.
// Returns false with a reason if a line isn't a code.
bool CheatFromCodes(const std::string &name, const std::string &codes, Cheat *out, std::string *error);
// Adds the cheats from another file (e.g. one downloaded by the user) that this one doesn't have by name.
int MergeCheats(CheatFile *into, const CheatFile &from);

} // namespace maxps2
