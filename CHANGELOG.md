# Changelog

## Unreleased

- Search: no hitch on long lists any more. Matches by an item's own name show at once, matches by other items of the same look follow a moment later.
- Search: a look whose item names loaded late is found, too, without a reload.
- Search: upper and lower case no longer matter for Cyrillic and accented letters.

## 2.1.0

- Recipes for your other characters: switch the Recipes list from "this character" to "all my characters" (same realm and faction). Dots in class colours show who can learn a recipe now or later, the tooltip has the details, and Start buying works as before.
- Settings > Characters: the characters TransmogSweep knows, their professions, and a button to forget one.
- Other languages than English: the colour filter and sets by name are off (they read English item names); the game's item sets work as before.
- German translation: on a German client the addon speaks German.
- The window can be resized: drag the grip at its bottom right (70 % to 160 %), double-click resets. The size is kept, and with VendorFloor installed both share one size.
- Disenchant value: with VendorFloor installed, the Appearances list and Gallery show what disenchanting each item brings. A green arrow marks the ones that pay their price back: learn the look, disenchant, and it cost nothing. Sort by the column in the list. Settings > Auction house > Show disenchant value.
- Gallery view: switching the vendor price column in the settings no longer puts column headers over the icons.
- Hiding an item while it is being bought no longer loses the purchase (it is still confirmed and kept as bought).
- List: the sort arrow stays on the header's line in narrow columns, and the auction house's money no longer shines through at the bottom left.
- Set complete: the toast comes right after learning the last piece, also for gear with random suffixes ("of the Boar") and for looks learned through another item. Sets wrongly remembered as complete are corrected and no longer keep the toast away. After the update the collection is read once in the background.
- Sets: the list is there about a second after a login or reload. The collection is only read again after a game update.
- No more short freeze two seconds after the first look you learn in a session: the set list is built over several frames.
- Sets: pieces with rarer names (Eyepatch, Pads, Woolies, Surcoat, Coronet and others) now belong to their set, so a set only counts as complete with them.
- Scan: the tooltip names what each list reads and how long it takes.
- Auction house tabs: long names are no longer cut ("TransmogSwe...").
- Russian client: the dot between texts no longer shows as a box.
- Settings window: Cancel in the colour picker no longer saves a colour, and imported looks keep working without a reload; the version shows only once.

## 2.0.1

- Long set and item names are no longer cut off in the list.

## 2.0.0

TransmogSweep 2.0: transmog sets, known items marked outside the auction house, a Gallery view, a set complete toast, VendorFloor's full scan as the base, and a new look.

### New

- Sets: a fourth list next to Appearances, Recipes and Collectibles. Per transmog set: the pieces you have, the ones you miss, which of them are on sale and what completing the set costs. Near complete or cheapest first; click a set for its pieces, click a piece to check and buy it. Game item sets come first, other gear forms sets by its name.
- Set complete: a toast with the set's name, a piece's icon and a sound when an appearance you learn completes a set. Click it at the auction house to open Sets; move it in Edit Mode.
- Known items outside the auction house: at merchants, in your bags, bank, mail and guild bank. Green with a tick for what your character knows, amber for later (skill or level too low), red for what it can never use. Each place, colour and opacity can be set. Works with the game's bags and with Baganator. Replaces "Already Known?".
- Gallery view: large icons with name and price, the default; switch to List at the bottom.
- VendorFloor's full scan: with VendorFloor installed and a full scan of the last hour, the lists are built from it instead of a search of their own, and rebuilt when VendorFloor scans again. Buying still checks the live auction and needs your click.
- Caged battle pets are listed one row per pet and checked against your pet journal.
- Settings in tabs: List, Auction house, Known items and Look, with Export and Import at the bottom.
- Share settings: Export gives your settings as one line of text; Import shows every change before anything is applied.
- What's new: after an update a window lists the changes once; the sparkle button in the settings header opens it any time.
- Report a bug: the bug button in the settings header gives the link for a new issue and a report to copy (version, client, the errors the addon caught). When the addon causes a Lua error, a small message says so once (never in combat).
- Window look: opacity, background colour (or none) and an accent colour of your own.
- Commands: /ts and /tsw open the settings.

### Look

- The tab in a new look in TransmogSweep purple (styles Logo, Slate, Graphite): its own header with the logo, the lists as a switch, symbols on the buttons, flat panels. Style "Blizzard (game look)" keeps the old look.
- Drag the header (or the game's title bar) to move the whole auction house; it opens there next time. Right-click the header puts it back.
- No text is cut off any more.

### Fixes

- No more taint: opening the settings from the game's options no longer closes them, and the game's popups and Escape menu stay untouched (no more blocked actions).
- No more short stutters in the bags while item data loads, also with Baganator.
- Random suffix items ("of the Bear") show and check the suffix that is actually on sale.
- Buying stops after three items in a row that are gone and asks for a new scan.
- A failed search of another addon no longer ends a TransmogSweep scan.
- Unique appearances show the same item each time.

## 1.5.1

- Code cleanup, no change in behaviour.

## 1.5.0

- Collectibles: a third list next to Appearances and Recipes with the companion pets, mounts and toys on the auction house your account has not collected yet, cheapest first. Filter by pets, mounts or toys with the button in the top row. Collected comes from the item tooltip ("Collected", "Already known"), the pet and mount journals and the toy box.
- Settings > Auction house > "Max cost after vendoring" takes any amount now: choose "Cost up to" or "Profit of at least" and type the amount, e.g. 10s, 1g 50s or 75c (a plain number counts as silver). Limits set with the old list are kept. Thanks to Blitz1775 for the feedback.
- Fixed: uncollected armor and weapons your current character cannot wear (for example mail on a cloth wearer) were missing from the list. The game reports those as "cannot collect" and shows no collection line in the tooltip; now the collection API decides for them. Thanks to Blitz1775 for the report.
- Fixed: random suffix items ("of the Boar", "of the Bear" …) could be missing from the list. Their appearance and tooltip are now read from the item with its suffix.

## 1.4.0

- Optional vendor column (off by default, turn it on in the settings): what a vendor pays for each item. Shown in green when it is more than the auction price; click the header to sort by profit (vendor price minus auction price). The item tooltip shows the vendor price and the profit too.
- Settings > Auction house > "Max cost after vendoring" (no limit by default): lists only appearances whose auction price minus the vendor price stays within the limit, from "Profit of 10 silver or more" and "Break even or profit" up to 1 gold. With Unique appearances on, each look shows the item that costs least after selling it. Thanks to PanoramicPanda for the suggestion.

## 1.3.0

- Minimap button (LibDBIcon), so minimap button collectors pick it up. It can be turned off in the settings.
- Code cleanup, no change in behaviour.
- Settings window: "More from Bencepo" button in the footer links to all Bencepo addons (BencepoUI 6).

## 1.2.2

- Much faster and smoother scans and scrolling: idle `OnUpdate` sleeps outside active scans/purchases, tooltip scanning reads `C_TooltipInfo` directly without allocating temporary tables, verification runs in smooth 3.5 ms frame slices, search and max-gold inputs are debounced, scrolling only redraws visible rows, and already-collected items are pruned after verification to keep memory and SavedVariables small.
- Fixed: recipes beyond #300 are no longer dropped after reload or skill updates (verified asynchronously without freezing); items without cached links no longer cause Lua errors on hover or buy; completionist mode (`unique = false`) no longer gets stuck on cached `"other"` verdicts; the list no longer shifts under the cursor while a purchase is under way; closing the auction house mid-scan no longer leaves items stuck pending.
- Shared settings window updated to BencepoUI 5.

## 1.2.1

- No Lua error when the game hides an error line from addons ("secret" values) while TransmogSweep watches for the "Internal auction error" after a purchase.
- English only: the German description in the addon list is removed.
- The shared settings window (BencepoUI) is now one version for all Bencepo addons. The hint in its title row ("drag to move …") no longer runs into the title and version: it is shortened or left out when there is no room.
- Code cleanup, no change in what is found or bought.

## 1.2.0

- Recipes: a second list next to Appearances with the recipes your character has not learned yet, for its own professions, cheapest first. Buy them top to bottom like appearances.
- "Learnable now" (on by default) shows only recipes your skill, level and other requirements allow today. Off: recipes for later too, their required skill in red.
- Profession filter, required skill column, right-click hides a recipe, Alt+click shows a diagnosis.
- The chosen list (Appearances or Recipes) carries a tick. The status line moved to the bottom of the window.

## 1.1.1

- New icon in the addon list and on the minimap button, part of the new Bencepo logo family.

## 1.1.0

- Faster scans: looks the game already showed as collected are remembered, so later scans only check new items.
- The list shows up as soon as the auction house has answered and fills while your collection is checked. You can start buying right away.
- Shorter pause between two purchases.
- Colour filter: looks whose item names suggest a colour (Crimson, Ebon, Azure …), across all items that share the look.
- The search also finds a look through the names of the other items that share it.
- Slot and colour lists open reliably (own list instead of the game menu).

## 1.0.0

- TransmogSweep tab in the auction house window: every transmog appearance you have not collected yet, cheapest first.
- Fast scan of weapons and armor only, any time, no 15-minute wait.
- Collected status account-wide, as the game's own item tooltip shows it.
- Unique appearances (one row per look) or completionist mode; optional filter for your class, plus search, slot, maximum price and level.
- Buy from the top of the list with one button: after each purchase the next item is checked by itself.
- Bought looks stay hidden until learned. Right-click hides a look, Ctrl+click previews, Alt+click shows a diagnosis for bug reports.
- Settings window of its own with a "Report a bug" button.
