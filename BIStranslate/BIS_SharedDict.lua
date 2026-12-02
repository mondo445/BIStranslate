-- BIS_SharedDict.lua
-- Optional read-only dictionary: [source text] = translation. Ships empty; fill it by hand.
-- Lookup order: user dictionary -> cache -> this table.
BIS_SHARED_DICT = BIS_SHARED_DICT or {}
