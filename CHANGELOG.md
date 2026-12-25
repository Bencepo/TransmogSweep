# Changelog

## Unreleased

TransmogSweep 2.0: a new look for the auction house tab and the settings, a Gallery view, a window look of your own, short commands, caged battle pets one by one, and fixes for taint, scans, random suffix items and the Gallery.

### New

- Settings reorganised: "Learnable now" joined the other list filters in List > List, the set complete toast is a section of List, the General tab is now called Known items (the tinting outside the auction house), and the Minimap button moved to Look > General.
- VendorFloor's full scan as the base: when VendorFloor (new version) has made a full scan in this session, Appearances, Sets, Recipes and Collectibles are built from it instead of a search of their own, in the background a few hundred items per frame. A new full scan in VendorFloor rebuilds the list by itself ("Using VendorFloor's full scan of 14:32"); a list you switch to is built from it too. The line at the bottom names the source: VendorFloor scan or own scan. Without VendorFloor, or with a scan older than an hour, Scan searches the auction house itself as before; a click on Scan when the list already shows VendorFloor's scan searches anew. Buying is unchanged: each purchase checks the live auction first and needs its own click.
- Settings in tabs (BencepoUI 33): List, Auction house, Known items and Look. A centred header with the logo next to the name, What's new, Report a bug and Website as round buttons, and Export and Import at the bottom. Sections inside a tab are always open; the window opens on the tab you used last; a tab taller than the screen scrolls.
- Report a bug (round bug button in the settings header): a window with the link for a new issue and a report to copy: version, game client, language, the errors this addon caught (with how often) and its last steps. "Clear errors" empties the list.
- When this addon causes a Lua error, a small message says so once per error and session (never in combat); a click opens the report.
- What's new: after an update, once per version, a window lists the changes of that version. Switch "Show after an update" in it; the round sparkle button in the settings header opens it any time.
- Share settings: Export gives your settings as one line of text, Import takes such a line and shows each change ("setting: now -> new") before anything is applied. Window positions, histories and records are not part of it.
- Shared toolkit updated to BencepoUI 35: the round buttons in the settings header (What's new, Report a bug, Website) keep at least 14 px from the logo; with a long name they move closer to the edge and get a little smaller instead of touching it, the close button takes the same size.
- Known items: gear, pets and other items show a small dot in the corner (tick when known); only recipes keep the tint over the whole icon.
- Known items with Baganator: the tint moves with the items when you sort the bags; empty slots stay clear.
- New: Sets, a fourth list next to Appearances, Recipes and Collectibles. Per transmog set: how many pieces you have, which are missing, which of those are on sale and what completing the set costs. Near complete first (or cheapest to complete), sets of your class by default, with All classes and Also with nothing on sale as switches. Click a set to show its pieces, click a piece to check its price and buy it, one click per purchase as always. Pieces you bought but have not learned yet are shown as bought and left out of the cost. Uses the Appearances scan.
- New: Sets are built from your appearance collection: the game's item sets (tier, dungeon and Forever's own sets) come first, marked game set, with every armour piece you have and miss. Gear outside item sets forms sets by name: at least three armour slots of one armour type whose names share a stem, such as Hero's Helm, Hero's Boots and Hero's Gloves, with a cloak of the same name. Item names load in the background the first time and are kept for the next session.
- New: known items are tinted outside the auction house, at merchants (with buyback), in your bags, bank, mail and guild bank. Green with a tick: known to your character (a learned recipe, a pet, mount or toy you have, an appearance you have collected, also through another item). Amber: later, your skill or level is too low. Red: your character can never use it (wrong class, armour type or profession); merchants keep the game's own red for those. Items new for you stay as they are. Settings > Known items: on or off, each place on its own, the three colours with their opacity, and the tick. Works with the game's bags; with Baganator, its bags get the tint too. This replaces "Already Known?".
- New: a toast when an appearance you learn completes a transmog set (game sets and name sets alike): "Set complete!", the set's name in its quality colour with its pieces, a piece's icon and a sound. Each set once; sets that were already complete bring no backlog. Click it at the auction house to open the Sets view. Move it in Edit Mode. Settings > List > Sets: on or off, the sound and Test.
- New command /tsw (or /transmogsweep) opens the settings.
- Short command /ts opens the addon (next to the long one).
- New: Gallery view, large icons with name and price; List and Gallery switch at the bottom. Gallery is the default. Same clicks and tooltips as the rows.
- Appearance > window look: opacity and background colour of the addon's windows (apply at once; the settings window keeps its own colours and stays solid), the background can be switched off entirely, and an accent colour of your own (applies after a reload), with Reset look.
- Colours of the logo: warm black with the epic purple. Settings > Appearance > Style: Logo, Slate or Graphite; applies after a reload.

### Look

- The tab in the menu look: it covers the auction house's frame with a header of its own (logo, name, Appearances / Recipes / Collectibles as a segmented control, settings and close as round buttons), search and filters in two rows under it.
- The auction house tab in the menu's look: flat panels with a thin line, the input fields as dark wells, the gear as an icon. Appearance > Style "Blizzard (game look)" keeps the violet look of before.
- Tab: logo and name centred in the header; Appearances / Recipes / Collectibles in their own row in the look of the buttons, all rows centred. The auction house's close button is hidden while the tab shows, and the auction house tabs at the bottom take the tab's look.
- List and Gallery as symbols, Appearances / Recipes / Collectibles and Scan with symbols.
- The auction house's own close button stays, drawn in the tab's round look (closing it from addon code taints the game's panels).
- New look of the settings window: the logo large at the top with the name in Cinzel, Report a bug, Ko-fi and the website as round buttons, the main actions as tiles with icons, sections with icons and switches instead of tick boxes.
- The settings window keeps Show hidden appearances and Forget purchases on top; the settings below are in sections that open and close with a click on their heading (List, Auction house, Recipes, General, Appearance), all closed at first. The window is only as tall as the open sections.
- Section titles are centred; dropdowns stay inside the window (a long choice uses a smaller font) and show a chevron.
- Settings: the options of a section are centred from top to bottom; with one column also from left to right.
- Settings: switch labels and slider bars always stay inside their section (smaller font or a second line where needed).
- No text in the windows is cut off any more: buttons, tiles and dropdowns grow or wrap to fit their text.
- Readable without a background: with the window background off, the texts get an outline.
- The logo in the game (header of the windows) is round now, without the dark square corners, so it fits every background colour.
- Shared settings window (BencepoUI 20): simpler and faster code, no visible change.
- Shared settings window (BencepoUI 21): the colour boxes of the window look (background and accent colour) open a small colour picker in the addon's look, with 16 presets and a hex field, instead of the game's. The prompt to reload after a style or accent change is a small window in the same look.
- Shared settings window (BencepoUI 22): a background colour of your own under Appearance > window look now also colours the panels and lists, darker than the frame so the texts stay readable. The colour picker offers a light silver grey instead of a second blue.
- Shared settings window (BencepoUI 23): with a bright background colour of your own (white, silver grey, yellow) the panels, lists and round buttons stay dark enough for their texts and icons to stand out. The settings window keeps the style's own colours completely, frame lines included.
- Window look (BencepoUI 24): the round settings and close buttons have no discs any more. With a background colour of your own the header bar takes a dark shade of it, so the name and the icons stay readable on a bright colour. A new background colour applies at once to the whole window (background, header, scroll bar, auction house tabs), no reload needed.
- Window look (BencepoUI 25): with a background colour of your own the header is near black behind the logo, the name, the gear and the close button, and fades into your colour below, without a hard edge.
- Auction house close button (BencepoUI 26): only the X, light grey and in the accent colour on hover, without the ring around it.
- Shared toolkit updated to BencepoUI 27 (Edit Mode helper and snapping; the dark header gradient on a bright window background now lies above the background, which this window already did); no visible change here.
- Auction house tabs (menu look): the text of the selected tab now sits in the middle like on the other tabs; before, the game moved it down (BencepoUI 28).
- Auction house window: drag it by TransmogSweep's header, or by the game's title bar, to move the whole auction house; it opens at that spot next time. It stays where you drop it, without snapping (also with Edit Mode's Snap on). Right-click the header puts it back at the game's place. VendorFloor uses the same spot (BencepoUI 28).
- Shared toolkit updated to BencepoUI 29 (choices as dropdown rows in the Edit Mode panel, for SwingCast's strip presets later); no visible change here.
- Shared toolkit updated to BencepoUI 30 (a confirm dialog in the popup look, for ProfCD's questions later; Edit Mode panels can be redrawn by the addon); no visible change here.
- Simpler code in TransmogSweep itself: one reader for all item tooltips, shared helpers for the game's text patterns and the search boxes, unused internals removed. No visible change.

### Fixes

- VendorFloor's full scan reaches the lists again: VendorFloor stops waiting for the last few auctions whose item data never loads (up to half a percent of a big auction house) and then marks its scan as not complete, and TransmogSweep refused every such scan, so Appearances kept searching on its own. A scan is now taken unless it left out more than 2 % of the auctions (VendorFloor tells how many). `/tsw debug vf` prints why VendorFloor's scan is or is not used, and with it on, each later decision (ScanDone, opening the auction house, switching lists, Scan).
- Known items in the bags: short stutters (about 50 ms with Baganator) while item data loads or a weapon skill goes up. Each retry for an item that was still loading tinted every button again and made Baganator redraw all of its buttons; now only the buttons of items that have loaded are tinted again, and Baganator redraws only when one of its items has an answer. A weapon or defense skill point no longer resets anything (only a profession's rank does), and learning an appearance, recipe or pet works out only that kind of item again.
- Set complete: the toast comes within a second or two of learning the last piece, also when the auction house was not opened this session (it could come 30 seconds to minutes later). The sets of the learned item are judged at once from the item names read before: game item sets as soon as every piece the item's tooltip lists is known by name, name sets after one full read of the collection, which now runs once in the background after login when it never ran. A look just learned counts as collected even while the game's collection is still catching up. The toast never waits for Edit Mode. /tsw debug sets prints the timing of each step in chat, for bug reports.
- Sets: sorting by a column now sorts every row by it, in both directions: To complete by the actual cost (sets under 1 gold no longer come after the 1000 gold ones; sets with nothing on sale last), Missing, Set, Collected and Auction house as well. Click a header again to reverse it.
- Sets: the scan's status and the summary under the list each keep one line and no longer lie on top of each other; a text too long for its room gets a slightly smaller font instead of being cut.
- Sets: the sets of the last Appearances scan show right away; before, their items waited until the whole collection was read, so the view stayed empty and looked as if it needed a scan of its own. While the collection is still read, the list says how far it is and that the Appearances scan is used, no new scan needed.
- Sets: switch between Appearances and Sets even while the appearance scan is still running; both use the same scan. Set data that comes in late is picked up. /ts sets prints where the sets come from and why sets were left out.
- Gallery (Appearances and Collectibles): the tiles size themselves so that exactly four rows fill the list, with no empty space below. Smaller icon and padding; names take at most two lines, a smaller font before a third and are never cut off; the price stays on one line.
- Fix: the window stayed empty after the Sets view came in (Lua error when building the window).
- Fix: the Settings button in the window header works again (the header, which drags the auction house, lay over it).
- Buying: an item the auction house no longer has is asked about at most three times, and after three items in a row that are gone the price check stops and asks for a new scan instead of going on through the list. Random suffix items show the tooltip of the suffix that is actually bought.
- Fix: the settings toolkit no longer taints the game's popups and Escape menu (blocked actions such as stopping a cast or opening the spellbook).
- Options > AddOns > TransmogSweep > Open: the game's options stay open behind the TransmogSweep settings. Closing them from the addon tainted the game's panels (blocked actions afterwards).
- Fix: a failed auction house search of another addon no longer ends a TransmogSweep scan whose list is already shown (items still being checked could stay hidden until the auction house was reopened).
- Fix: after hovering the Gallery, the first row of the List view no longer stays highlighted.
- Gallery: scrolling moves whole rows of tiles, so an item keeps its column. At the end of the list the tiles no longer shift sideways, and the scroll bar steps by rows.
- Random suffix items ("of the Bear"): the tooltip in the list shows the item with its suffix, with the same collection line TransmogSweep reads. The diagnosis (Alt+click) reads that tooltip too.
- Unique appearances: when several items of one look cost the same, the same item (by name) is shown for it every time, also after a reload.
- Collectibles: battle pets sold in a pet cage are listed one row per pet, with the pet's name and icon, and checked against your pet journal. Before, all caged pets were one row (or missing), and buying could pick the cage of another pet.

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
