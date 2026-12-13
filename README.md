# RingPages

A World of Warcraft **Forever** addon that adds extra pages to the gamepad **Start** menu ring, in the game's own ring style.
Page with **LB / RB** like the built-in pages. Point the right stick at a slot and let go to use it; no A press needed.
Items that need placing or a target (a campfire, some quest items) keep the ring open: the slot lights up and **RT** confirms.

![Main menu ring](https://raw.githubusercontent.com/Discobrick/RingPages/master/.previews/01-main-menu.png)

## Pages

Ring order: **Items** ← *the game's 3 pages* → **Quest Items** → **Phrase pages** → **Macros** → **Character Macros** → **Addons**.
A type that fills more than 8 slots spills onto more pages (Items 1, Items 2, …).

Most pages fill themselves: Items, Quest Items, Macros and Addons are built from your bags, your macros and your minimap buttons each time the ring opens. You can't pick or pin specific items on them. Only the phrase pages are yours to edit (see Settings). To put something specific on the ring, make a macro for it.

| | |
|---|---|
| **Items**: usable items from your bags, recipes left out. Stacks show their count. ![Items](https://raw.githubusercontent.com/Discobrick/RingPages/master/.previews/02-items-1.png) | ![Items, page 2](https://raw.githubusercontent.com/Discobrick/RingPages/master/.previews/03-items-2.png) |
| **Quest Items**: items you can use, or that start a quest. ![Quest items](https://raw.githubusercontent.com/Discobrick/RingPages/master/.previews/04-quest-items.png) | **Phrases**: send a chat line to instance, raid, party or say. `%s` becomes your target's name. ![Phrases](https://raw.githubusercontent.com/Discobrick/RingPages/master/.previews/05-phrases.png) |
| **Macros**: account and character macros. ![Macros](https://raw.githubusercontent.com/Discobrick/RingPages/master/.previews/06-macros.png) | **Addons**: the minimap buttons of your other addons. ![Addons](https://raw.githubusercontent.com/Discobrick/RingPages/master/.previews/07-addons.png) |

## Settings

Options → AddOns. Both pages work fully with a controller.

**RingPages** turns each page type on or off.

![Settings](https://raw.githubusercontent.com/Discobrick/RingPages/master/.previews/08-settings.png)

**RingPages Phrases** edits the phrase pages. Pick a page, add or delete pages, rename them and edit up to 8 phrases each.
Delete asks for a second press on the button itself. Typing needs a keyboard or an on-screen keyboard (Steam, Windows, PadChat).

![Phrase settings](https://raw.githubusercontent.com/Discobrick/RingPages/master/.previews/09-settings-phrases.png)
![Custom phrase page settings](https://raw.githubusercontent.com/Discobrick/RingPages/master/.previews/10-settings-phrases-custom.png)
![Custom phrase page on the ring](https://raw.githubusercontent.com/Discobrick/RingPages/master/.previews/11-custom-phrase-page.png)

`/ringpages` opens the settings.

## Install

Copy or link the `RingPages` folder into `World of Warcraft\_forever_\Interface\AddOns\`.

## Known limitations

- **Too many pages break the page indicator.** The dot row under the title sits on the game's fixed-size plate. Around 11 pages (one dot each) fill it, as in the screenshots above. Past that, the dots and the LB/RB icons run off the plate's edges. Paging still works, but it looks broken. Turn off page types you don't use, or keep fewer phrase pages, to stay under the limit.
- Combat: all pages work in combat, but they show your bags as they were when combat started; bag changes during combat show up after it. In combat, `%s` in a phrase only uses your hard target (not soft targets).
- **Using items while moving can be unreliable.** While one of the added pages is open, the left stick walks digitally (8 directions, full speed). If you were already walking when the page opened, you keep walking normally until you let go of the left stick or start aiming. Aiming without letting go first stops you until you push the stick again, and quick flicks may then need a short hold to register. Standing still is the reliable way to use items.
- Each settings page must fit on screen without scrolling, or the controller can't reach the rows below the fold. This can happen at a very large UI scale.

## License

Copyright (C) 2026 Emils Kaldbergs. RingPages is free software under the [GNU General Public License v3.0](LICENSE): use, change and share it freely. Keep the copyright notice, and if you share a modified version, share its source under the same license.

Improved something? Please send it back as a pull request or an issue, so everyone gets it.
