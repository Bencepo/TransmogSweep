# Notes for Claude

TransmogSweep: auction house tab for WoW Forever (modern C_AuctionHouse and C_TransmogCollection APIs, Lua 5.1) that lists uncollected transmog appearances and buys them top to bottom. Author and rights holder: Bencepo. All rights reserved, no open-source license.

## Layout

- `TransmogSweep.lua`: everything (scan, collected checks, list, buying, window, settings, events).
- `Libs/BencepoUI`: shared settings-window toolkit of all Bencepo addons; `opts.bugUrl` gives the "Report a bug" button. It must be the same file in each addon (canonical: minor 23, Dec 2026: sections (centred titles), banner, styles, sound picks, crest header, tiles, switches, compact header, texts never cut, dropdowns kept inside the window, skin helpers for own frames, UI:RoundButton, UI:ArtTex, UI:Coins, buttons with icons, centred compact header, UI:SkinAHTabs, UI:SkinCloseButton, labels and slider bars fit their section, sections centred (top to bottom, one-column ones also left to right), window look per addon (UI:Look, sec:WindowLook, UI:Paint: opacity and background live, accent after reload), opts.addon required, own reload prompt and colour picker in the look of UI:ShowLink (StaticPopupDialogs and ColorPickerFrame untouched), UI:PickColor for an addon's own colours (optional opacity slider), UI:AskReload(T, text), a background colour of the window look also colours panels and wells (minor 23: kept dark by luminance for contrast on a bright colour; settings windows keep the style colours completely; no background colour with WindowLook noOpacity); art in Libs/BencepoUI/art: icons, shapes, Cinzel font under OFL; the radar card art (radar_face*, arc*, glow_sq, sweep, donut*) only in Bonanza, the one addon using it). Change it in one repo, bump the LibStub minor, copy it to the others: two different copies with the same minor make the result depend on load order.
- `Libs/LibAHTab`: the auction house tab (same library as Auctionator and VendorFloor).
- `media/logo.png`: project logo for CurseForge, Wago and the website (not packaged).

## What was learned in game (Forever)

- Scan with `SendBrowseQuery` filtered to item classes 2 and 4, not `ReplicateItems`: the full scan reads 250k+ auctions and is slow.
- The source ID comes from `C_TransmogCollection.GetItemInfo(itemID)`. `ItemKeyInfo.appearanceLink` is only used when `GetSourceInfo(id).itemID` matches the item.
- `AccountCanCollectSource` returning `hasData=true, canCollect=false` means the look is settled for the account (tooltip shows no collection line): leave it out. The collection API still reports `isCollected=false` for those. Exception: Forever also answers `canCollect=false` for gear the current character cannot wear (mail on a cloth wearer, Pillager's Gloves 15560, Dec 2026) while the item is not collected, and the tooltip then shows no line at all. When `PlayerCanCollectSource` is false and `GetSourceInfo().isCollected == false`, the item is kept (`e.api`) and the collection API decides instead of the tooltip.
- Random suffix items ("of the Boar"): the plain item ID can have no appearance and no collection line in the tooltip. Source and tooltip come from `item:ID::::::suffix` built from `itemKey.itemSuffix` (`e.suffixLink`); the tooltip cache was reset once (`tipCacheV` 2).
- The tooltip line ("You haven't collected this appearance" / "...but not from this item") is the verdict shown to the player and wins over the API. Fallback to the API when no tooltip shows any such line (transmog switched off on the character).
- Forever's auction house sends `AUCTION_HOUSE_SHOW_ERROR` 10 (DatabaseError, "Internal auction error") about 0.1 s after a buyout that then completes. It is hidden right after our own bid and only counts as a failure when no `AUCTION_HOUSE_PURCHASE_COMPLETED` follows within 2 s.
- Item search results can be stale from the cache: read only after `ITEM_SEARCH_RESULTS_UPDATED` for our item key (or 2.5 s), and wait 0.8 s after a purchase before the next search.
- Recipes (item class 9, subclass per profession): known comes from the tooltip line `ITEM_SPELL_KNOWN`, cached per character. In Forever's recipe tooltip "Requires <Profession> (n)" comes after the "Use:" line, and recipes that make an item show that item's tooltip in between (with its own "Requires Level"). So the last skill line counts, compared with the character's rank as well as by its red colour; "Requires Level" is ignored.
- The list keeps the scanned price and a fixed tie order (price, name, source); after a purchase only that row is removed, no rebuild, so the next row stays under the cursor.

## Rules

- English only: UI texts and descriptions, no translations, no `Notes-xxXX` in the .toc. Buttons in the UI instead of chat commands. Settings in the BencepoUI window, not in Blizzard's options.
- Every purchase needs a click (hardware event); never buy automatically.
- Lua allows at most 200 locals in the main chunk and `TransmogSweep.lua` is close to it (about 186, Dec 2026); the game then refuses the whole file. Put new top-level helpers into a table (like `Pet`) instead of new `local`s.
- CI runs luacheck and LuaLS with the WoW API annotations; LuaLS must report zero diagnostics or the release stops. New Blizzard globals go into `.luarc.json`.
- Release: new version heading at the top of `CHANGELOG.md` (`## 1.0.1`), push to `main`; the workflow tags, builds and uploads to CurseForge and Wago (secrets `CF_API_KEY`, `WAGO_API_TOKEN`). The release reaches players right away, so test changes in the game before pushing.
- Release rhythm (Ben, Nov 2026): at most one release per addon per week. Tested changes are collected under `## Unreleased` at the top of `CHANGELOG.md` (the workflow only releases a numbered heading, so pushes to `main` with `## Unreleased` release nothing); the weekly release renames it to the version. Exception: hotfixes for Lua errors or a broken core feature go out at once.
- Comments (Ben, Dec 2026): before each release read the comments on CurseForge (and Wago, if any) and take open requests and bug reports into the release. After the release, reply to everyone whose topic it covers (what changed, which version). Every reply is drafted first and posted only after Ben's go.
