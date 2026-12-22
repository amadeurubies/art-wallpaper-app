# Art Wallpaper

A Mac app that hangs a different painting on your desktop every so often, with a small museum label. It comes with 594 public-domain paintings and prints, sorted into 33 collections, and it learns which ones you like.

![Monet's The Magpie filling a desktop, with a label in the bottom left corner](docs/images/wallpaper-fill.jpg)

![Velázquez's Las Meninas shown whole on a dark wall, with its label beside it](docs/images/wallpaper-whole.jpg)

## Install

You need macOS 14 or later, on Apple silicon or Intel.

1. Download the zip from [Releases](https://github.com/amadeurubies/art-wallpaper-app/releases), open it and move **Art Wallpaper** to your Applications folder.
2. Open it. macOS will say it can't check the app, because it isn't signed with a paid Apple developer account. Choose **Done**, then go to **System Settings → Privacy & Security**, scroll down and choose **Open Anyway**. You only do this once.
3. Pick some collections and press **Start**. Nothing on your desktop changes until you do, or until you choose **Show now** on a painting.

The app then lives in the menu bar, where you can rate the current painting, skip it, go back or pause.

If you'd rather not approve an unsigned app, [build it yourself](#build-it-yourself). It takes one command.

## Choose what you see

![The Collections page, with tiles for famous paintings, the author's preferences and each genre](docs/images/collections.jpg)

- **Start here:** Famous paintings, or Author's preferences.
- **Genres:** from medieval painting to early abstraction, including Japanese prints, Chinese and Korean ink, and Persian, Ottoman and Indian painting.
- **Themes:** calm, dramatic, sea, mountains, night, snow, interiors, portraits and more.
- **Your own pictures:** add any image from your Mac.

Tick as many as you like. You can also show any single painting from the Gallery.

## Rate paintings

![The Rate page comparing two paintings side by side](docs/images/rate.jpg)

Give paintings one to five stars, or pick between two side by side. Favourites come round more often, and one-star paintings stop appearing. You can change how strongly ratings count, limit the rotation to paintings you rated highly, or hide a painting for good.

## Change how it looks and when it changes

![The Style page, with a live preview above the label and picture settings](docs/images/style.jpg)

| Setting | Options |
|---|---|
| Label | On or off; any font on your Mac; size, position and colour; which details to include |
| Picture | Fill the screen, always show the whole painting, or decide automatically |
| Wall behind it | Matched to the painting, charcoal, black, gallery white or your own colour |
| How often | From every 5 minutes to once a day |
| Quiet hours | Hold one painting between two times |
| Time of day | Sunrises at dawn, twilight at dusk and moonlight at night, using sunrise and sunset in the nearest city you choose. This is on to begin with, and you can turn it off |
| Open at login | On or off |

## Privacy

Your ratings, settings and pictures stay on your Mac, in `~/Library/Application Support/Art Wallpaper`. Downloaded paintings are kept there too, up to a limit you can change in About (1 GB to begin with). There is no account and no tracking. The app goes online only to download paintings from Wikimedia Commons, the Metropolitan Museum of Art, the National Gallery of Art in Washington, the Cleveland Museum of Art and the Yale Center for British Art, which can see your IP address as any website can. It guesses your nearest city from your time zone and never asks for your location.

## Paintings and copyright

I chose the paintings supplied with the app by three rules:

- The artist died in 1955 or earlier, or is unknown and worked before 1850. Copyright has ended wherever it lasts for 70 years after death.
- The work was made before 1931. US copyright has ended on everything published before then.
- Its source publishes the image as public domain or CC0. Each painting in the Gallery links to that page.

These rules are careful, but they aren't a guarantee. A painting can be made long before it is published, and for some early 20th-century works the date of publication, which matters in the US, isn't certain. Some countries also protect art for longer: Mexico's term is 100 years after death, for example. If you plan to republish a painting rather than look at it, check the rules where you are.

Found a mistake in a label or a licence? Please [open an issue](https://github.com/amadeurubies/art-wallpaper-app/issues).

## Build it yourself

This needs Apple's Command Line Tools (`xcode-select --install`), not Xcode.

```sh
git clone https://github.com/amadeurubies/art-wallpaper-app.git
cd art-wallpaper-app
scripts/build-app.sh --install
```

[CONTRIBUTING.md](CONTRIBUTING.md) explains the code and how to add paintings.

## Uninstall

Turn off "Open Art Wallpaper when I log in", quit the app and move it to the Bin. To delete your ratings and downloaded paintings too, delete `~/Library/Application Support/Art Wallpaper`.

## Credits

By Ami Rubies. Built with AI. The code is under the [MIT Licence](LICENSE). The app includes the typeface [EB Garamond](https://github.com/octaviopardo/EBGaramond12), under the [SIL Open Font Licence](Resources/Fonts/OFL.txt). Thank you to the museums and Wikimedia Commons volunteers who make these images free to use.
