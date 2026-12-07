# RingPages

A World of Warcraft **Forever** addon that adds extra pages to the gamepad **Start** menu ring, in the game's own ring style.
Page with **LB / RB** like the built-in pages. Point the right stick at a slot and let go to use it; no A press needed.

![Main menu ring](.previews/01-main-menu.png)

## Pages

Ring order: **Items** ← *the game's 3 pages* → **Quest Items** → **Phrase pages** → **Macros** → **Character Macros** → **Addons**.
A type that fills more than 8 slots spills onto more pages (Items 1, Items 2, …).

| | |
|---|---|
| **Items**: usable items from your bags, recipes left out. Stacks show their count. ![Items](.previews/02-items-1.png) | ![Items, page 2](.previews/03-items-2.png) |
| **Quest Items**: items you can use, or that start a quest. ![Quest items](.previews/04-quest-items.png) | **Phrases**: send a chat line to instance, raid, party or say. `%s` becomes your target's name. ![Phrases](.previews/05-phrases.png) |
| **Macros**: account and character macros. ![Macros](.previews/06-macros.png) | **Addons**: the minimap buttons of your other addons. ![Addons](.previews/07-addons.png) |

## Settings

Options → AddOns. Both pages work fully with a controller.

**RingPages** turns each page type on or off.

![Settings](.previews/08-settings.png)

**RingPages Phrases** edits the phrase pages. Pick a page, add or delete pages, rename them and edit up to 8 phrases each.
Delete asks for a second press on the button itself. Typing needs a keyboard or an on-screen keyboard (Steam, Windows, PadChat).

![Phrase settings](.previews/09-settings-phrases.png)
![Custom phrase page settings](.previews/10-settings-phrases-custom.png)
![Custom phrase page on the ring](.previews/11-custom-phrase-page.png)

`/ringpages` opens the settings.

## Install

Copy or link the `RingPages` folder into `World of Warcraft\_forever_\Interface\AddOns\`.

## Known limitations

- **Too many pages break the page indicator.** The dot row under the title sits on the game's fixed-size plate. Around 11 pages (one dot each) fill it, as in the screenshots above. Past that, the dots and the LB/RB icons run off the plate's edges. Paging still works, but it looks broken. Turn off page types you don't use, or keep fewer phrase pages, to stay under the limit.
- Combat: the extra pages can't be opened in combat. If one is open when combat starts it stays open: LB/RB page through the extra pages only (the game's three come back after combat), and phrases keep the ring open after sending. Bag changes during combat show up after it.
- Each settings page must fit on screen without scrolling, or the controller can't reach the rows below the fold. This can happen at a very large UI scale.
