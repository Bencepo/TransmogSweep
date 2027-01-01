# TransmogSweep

**Collect transmogs from the auction house.** Every transmog appearance on the auction house you have not collected yet, cheapest first, as a tab in the auction house window. Also finds the recipes your character has not learned yet and the pets, mounts and toys your account is missing. Buy them top to bottom with one button.

**Website and live demo:** https://bencepo.github.io/transmogsweep/

![TransmogSweep in the auction house](https://bencepo.github.io/media/transmogsweep/demo.gif)

![Recipe mode: unlearned recipes for your professions, cheapest first](media/recipes.png)

## What it does

- **Its own tab.** Next to the tabs of other auction addons, which stay where they are.
- **Fast scan.** Only the item classes the list needs, a few seconds, repeat it any time.
- **What the game says.** Account-wide, exactly as the item tooltip shows "You haven't collected this appearance". Gear your current character cannot wear is checked against your account's collection, so a cloth wearer still finds missing mail and plate.
- **Unique appearances.** One row per look, the cheapest item. Off: every source you lack.
- **Filters.** Usable by my class, slot, search, maximum price, hide items above your level.
- **Cost after vendoring.** Type any limit, e.g. "cost up to 10s" or "profit of at least 50s": auction price minus what a vendor pays. An optional vendor column shows the vendor price and sorts by profit.
- **Recipes.** A second list: unlearned recipes for your character's professions, cheapest first. "Learnable now" keeps it to what your skill allows today. Switch to "all my characters" to find recipes for your alts (same realm and faction).
- **Collectibles.** A third list: companion pets, mounts and toys your account has not collected yet, cheapest first.
- **Sets.** A fourth list: per transmog set the pieces you have, the ones you miss, which are on sale and what completing it costs. A message tells you when a set is complete.
- **Gallery or list.** Large icons with name and price, or one row per item.
- **Known items outside the auction house.** At merchants, in your bags, bank, mail and guild bank: green with a tick for what your character knows, amber for later (skill or level too low), red for what it can never use. Each place and colour can be set. Works with the game's bags and with Baganator.
- **Disenchant value.** With VendorFloor installed, a column shows what disenchanting each item brings. A green arrow marks the ones that pay their price back.
- **Your size.** Drag the grip at the bottom right of the window (70 % to 160 %).
- **Buy top to bottom.** "Start buying" checks the first item, the next click buys it, then the next row is checked by itself.

## How to use

- Open the auction house, click the TransmogSweep tab, pick Appearances, Recipes, Collectibles or Sets, press Scan.
- Ctrl+click previews an item, right-click hides a look, Alt+click shows a diagnosis for bug reports.
- The minimap button opens the settings; it can be turned off there.

## Good to know

- English and German (Deutsch), following your game client's language.
- Nothing is ever bought without your click.
- Bought looks arrive in the mail and stay hidden until you learn them: wear the item or sell it to a vendor.
- Recipes count per character and only for the professions it has. A character shows up for the others after logging in on it once; open the Recipes list on it so what it already knows is noted.
- The colour filter and sets by name need an English game client.

## Feedback and bug reports

Found a bug or have an idea? [Open an issue](https://github.com/Bencepo/TransmogSweep/issues/new/choose), it takes a minute. No GitHub account? Comment on [CurseForge](https://www.curseforge.com/wow/addons/transmogsweep#comments). Every report gets read.

## More from Bencepo

All addons, live demos and guides: **https://bencepo.github.io**

Like the addons? Support them on Ko-fi: **https://ko-fi.com/bencepo**

## AI disclosure

The code was written with the help of an AI assistant (Claude). Bencepo designed the features, tests everything in game and maintains the addon.

## License

All rights reserved, see [LICENSE](LICENSE).
