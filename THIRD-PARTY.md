# What others made

Fort Mox's own code is under the MIT licence in `LICENSE`. That licence does not cover what is listed here. The full texts are in `licences/`.
The app shows them too, under Settings, Licences (`web/src/lib/licences.ts`): what you add here goes there as well.

## In this repository

| What | Made by | Licence |
| --- | --- | --- |
| `App/Fonts/Geist-*.ttf`, `web/public/fonts/geist.woff2` (Latin letters only) | [The Geist Project Authors](https://github.com/vercel/geist-font) | SIL Open Font License 1.1, `geist-OFL.txt` |
| `App/Fonts/Grenze-Medium.ttf`, `web/public/fonts/grenze-500.woff2` (Latin letters only) | [The Grenze Project Authors](https://github.com/Omnibus-Type/Grenze) | SIL Open Font License 1.1, `grenze-OFL.txt` |
| `Models/mtg_4kp_s_r4b_fp16.onnx`, finds a card's corners | [Diego Vazquez](https://huggingface.co/dhvazquez/mtg_card_pose_estimation), built on [DETRPose](https://github.com/SebastianJanampa/DETRPose) by Sebastian Janampa | Published as MIT, `card-models-MIT.txt`; DETRPose is Apache 2.0, `Apache-2.0.txt` |
| `Models/mtg_embed_fp16.onnx`, tells cards apart | [Diego Vazquez](https://huggingface.co/dhvazquez/mtg_card_identification_embeddings) | Published as MIT, `card-models-MIT.txt` |
| `Models/en_PP-OCRv3_*.onnx`, read text | [PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR) (PaddlePaddle, Baidu), turned into ONNX by [RapidOCR](https://github.com/RapidAI/RapidOCR) | Apache 2.0, `Apache-2.0.txt` |

The two card models were trained on pictures made from Magic card art, which their author uses under Wizards' Fan Content Policy and calls
non-commercial only. Keep that in mind before you use them for anything that isn't free.

`Models/fingerprints.fmx` holds numbers worked out from card pictures, with Scryfall's card ids. It holds no pictures, names or prices.

## Fetched when the app is built

| What | Licence |
| --- | --- |
| [ONNX Runtime](https://github.com/microsoft/onnxruntime), Microsoft | MIT, `onnxruntime-MIT.txt`; what it contains itself: `onnxruntime-notices.txt` |
| [OpenCV](https://github.com/opencv/opencv) | Apache 2.0, `Apache-2.0.txt` |
| [simdjson](https://github.com/simdjson/simdjson), 2018-2025 The simdjson authors | Apache 2.0 or MIT, `Apache-2.0.txt` |
| [libgit2](https://github.com/libgit2/libgit2) | GPL 2 with an exception that lets any program link to it, `libgit2-GPL-2.0-linking-exception.txt` |
| [libssh2](https://github.com/libssh2/libssh2) | BSD 3-clause, `libssh2-BSD-3.txt` |
| [OpenSSL](https://github.com/openssl/openssl) | Apache 2.0, `Apache-2.0.txt` |
| React, React Router, TanStack Query and what they need | MIT, `web-MIT.txt` |

## Cards, pictures and prices

The app fetches these itself, and none are in this repository: cards and pictures from [Scryfall](https://scryfall.com), prices from Cardmarket's
public price guide. Neither has anything to do with Fort Mox.
