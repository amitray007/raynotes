# Typo fixer evaluation

The web editor fixes real words typed in place of others, such as "form" for "from". It uses
[tinyfix](https://huggingface.co/paperweight/tinyfix) (MIT), a 1.9M-parameter model that reads
the words on both sides. `lib/typo/` runs it in plain Dart, so the app ships no ONNX runtime.

## Results

Measured on 2026-12-24 with the rules in `lib/typo/typo_checker.dart`. The rules were tuned on
other text and then frozen. A person judged each change in the chat text.

| Held-out text | Words | Result |
| --- | ---: | --- |
| `typos_heldout.txt` | 348 | 19 of 47 typos fixed (40%), no wrong changes |
| Real chat ([SAMSum](https://huggingface.co/datasets/knkarthick/samsum)) | 59,000 | 60 right fixes, 11 wrong: 1 wrong per 5,400 words |
| Hinglish ([one](https://huggingface.co/datasets/findnitai/english-to-hinglish), [two](https://huggingface.co/datasets/LingoIITGN/PHINC)) | 35,700 | 1 change |
| Raynotes strings in 15 other languages | 22,500 | No changes |

With the rules of the tinyfix package, the same model made 19 wrong changes in 30,000 words of
chat, such as "going to bed" to "going to be". The package's spelling list changed 1 in 7
Hinglish words, such as "nahi" to "nazi", so the app leaves misspellings alone.

About 70% of the right fixes in real chat restore an apostrophe ("its" to "it's"). Most
finger slips ("fist" for "first") are still missed.

## Files

- `typos.txt`, `clean_english.txt`, `clean_hinglish.txt`, `technical.txt`: written before any
  model run. A test keeps the three clean files unchanged.
- `typos_heldout.txt`: written after the rules were frozen.
- `eval.dart`: replays a file as typing through the shipped checker.
- `convert_model.py`: makes `assets/typo/tinyfix.bin` from `wrong-word.onnx` at revision
  `5b1491e3e3a59ca75a51a952912ca1200b172d87`. `vocabulary.txt` and `mixups.txt` are
  `wrong-word-vocab.txt` and `wrong-word-confusions.txt` from the same revision.

```sh
dart run tool/typo_eval/eval.dart tool/typo_eval/*.txt
```
