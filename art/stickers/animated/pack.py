"""Everything in the pack: the sixteen characters and the eight reactions."""

import characters
import scenes
from plain import reaction
from reactions import REACTIONS

CHARACTERS = characters.CHARACTERS | {name: reaction(name) for name in REACTIONS}
SCENES = scenes.SCENES | REACTIONS
