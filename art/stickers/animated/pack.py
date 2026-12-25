"""Everything in the pack: the sixteen characters, the eight reactions and the three
New Year greetings."""

import characters
import scenes
from new_year import GREETINGS
from plain import reaction
from reactions import REACTIONS

# What this project drew, in the order of the drawer.
DRAWN = REACTIONS | GREETINGS
CHARACTERS = characters.CHARACTERS | {name: reaction(name) for name in DRAWN}
SCENES = scenes.SCENES | DRAWN
