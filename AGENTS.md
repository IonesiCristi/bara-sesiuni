# Bara Sesiuni: steps for Claude

This file is for you when a person gives you the link of this project and asks to install, update or remove the bar.
A link with no other words is most often a wish to install it. If they only ask what it is, explain it and install nothing.
Many of them are beginners. Speak their language, use short sentences, and do all that you can do yourself.

## Install

1. It works only on a Mac with macOS 14 or newer and the Claude desktop app. If you run on Linux, this is a cloud session, and the
   person may still have a Mac: ask them to open a new session in Code in any folder on their Mac, and to send the link there.
2. Say in two sentences what comes: an app in `~/Applications`, and a small helper that loads in every Claude Code session. macOS will
   ask them for the Accessibility permission at the end. Their request covers this, so go on without a second question.
3. Run `xcode-select -p`. If it fails, Apple's Command Line Tools are missing, and git and the compiler come with them: run
   `xcode-select --install`, ask the person to press Install in the window that opens, and wait until they say that it is done. Do not get git
   another way, and do not download a ZIP: updates come through git.
4. `git clone https://github.com/IonesiCristi/bara-sesiuni.git ~/code/bara-sesiuni`. If it is there already, run `git pull --ff-only` in it. If the
   folder holds something else, take another one and say which. The folder stays after the install.
5. Read `install.sh`, then run `./install.sh` in that folder. It takes one to three minutes, so give it a time limit of ten.
   It needs no password and no `sudo`.
6. If the code does not compile, first ask the person to update the Command Line Tools (System Settings → General → Software Update).
   Only if that does not help, read `.build/errors.txt`, change what is needed for this Mac and say what you changed.

## What only the person can do

Send these three steps in one last message, in their language, because the first one closes this session too. Add that they can come
back to it from the list on the left if something does not work.

1. Quit the Claude app with ⌘Q and open it again, so that it loads the helper.
2. Open a session in Code. Click the orange note on the bar, then the button that opens the Mac's settings ("Open System Settings").
   If the note is gone: right click on the empty part of the bar → «Dă voie barei…».
3. Switch on "Bara Sesiuni" in the list: Privacy & Security → Accessibility. On a Mac in Romanian: Intimitate și securitate → Accesibilitate.

Do not quit the Claude app for them, and do not try to give the permission yourself: macOS asks the person.

## Update

1. If `~/code/bara-sesiuni` is not there, look where the person keeps it, or clone it again: the script finds the installed app by itself.
2. `git pull --ff-only`. If it refuses because of a local fix, `git stash` first, and bring the fix back only if the new version does not compile.
3. Look at what came (`git log --oneline ORIG_HEAD..` and the changes in `install.sh` and `mod/`), and tell the person in a sentence.
4. `./install.sh`, then pass on the steps that it prints. After a new build macOS wants the permission again, because it belongs to one build.

## Remove

`./uninstall.sh`, from the project's folder or from a new clone. It keeps text from files that was never saved, and says where. Then the
person restarts the Claude app. The project's folder stays: ask whether to delete it too, and first look for changes of theirs in it.

## When something does not work

- The bar's journal: `~/Library/Application Support/bara-sesiuni/bar.log`. `not allowed yet` means that the person has not given the permission yet.
- `split: … does not answer`: the helper is not loaded in that session. Restart the Claude app. `"$CLAUDE_CODE_EXECPATH" plugin list`
  must show `bara-sesiuni@skills-dir` (the desktop app does not put `claude` on the PATH).
- `Only the user's own approval`: the session was started from a phone or from claude.ai, and the Claude app does not let it show
  other sessions. This is a safety rule of the app. Do not work around it: the person clicks a session started on this Mac and drags the other one beside it.
- The rest is in `README.md`, under „Când ceva nu merge”.

## Change the code

- `Sources/` is the bar (Swift, no outside libraries). `Director.swift` decides the steps, `BarView.swift` draws the tabs,
  `Explorer.swift` and `FilePage.swift` are the files, `ClaudeWindow.swift` talks to the helper. `mod/` is the helper.
- `./try.sh 1 2 3` runs the tests three times with other random days. `claude plugin test mod` runs those of the helper.
- The bar must not send anything over the network, and must never write in the Claude app's own files.

## Send a fix back

When the person wants to propose a change to the project:

1. Read `CONTRIBUTING.md`. Fork with `gh repo fork IonesiCristi/bara-sesiuni --clone` (the person signs in to GitHub themself, with
   `gh auth login`), make a branch, change one thing only, and add a test for it.
2. Run `./try.sh 1 2 3`. All runs must end with `0 failed`. Then `./install.sh`, and let the person try it.
3. A pull request is public. Before you open it, look for private data in the change: names, paths with a user name, titles of sessions,
   the commit's email address. Show the person the text and the change, and open it only after their yes.
4. The owner reads and approves each pull request. Do not ask others to merge it.
