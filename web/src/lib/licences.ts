/** What others made and the app contains, for the Licences page. `THIRD-PARTY.md` says the same for people who read the code. */
export interface Credit {
  name: string
  by: string
  licence: string
  /** its texts, by their names in licences/ */
  files: string[]
}

export const credits: { title: string; items: Credit[] }[] = [
  {
    title: 'Fonts',
    items: [
      { name: 'Geist', by: 'The Geist Project Authors', licence: 'SIL Open Font License 1.1', files: ['geist-OFL'] },
      { name: 'Grenze', by: 'The Grenze Project Authors', licence: 'SIL Open Font License 1.1', files: ['grenze-OFL'] },
    ],
  },
  {
    title: 'Card scanner',
    items: [
      { name: 'Card finder', by: 'Diego Vazquez, with DETRPose by Sebastian Janampa', licence: 'MIT, Apache 2.0', files: ['card-models-MIT', 'Apache-2.0'] },
      { name: 'Card recognition', by: 'Diego Vazquez', licence: 'MIT', files: ['card-models-MIT'] },
      { name: 'PP-OCRv3', by: 'PaddleOCR (PaddlePaddle, Baidu) and RapidOCR', licence: 'Apache 2.0', files: ['Apache-2.0'] },
      { name: 'ONNX Runtime', by: 'Microsoft', licence: 'MIT', files: ['onnxruntime-MIT', 'onnxruntime-notices'] },
      { name: 'OpenCV', by: 'The OpenCV contributors', licence: 'Apache 2.0', files: ['Apache-2.0'] },
    ],
  },
  {
    title: 'Data and cloud backup',
    items: [
      { name: 'simdjson', by: 'The simdjson authors, 2018-2025', licence: 'Apache 2.0', files: ['Apache-2.0'] },
      { name: 'libgit2', by: 'The libgit2 contributors', licence: 'GPL 2 with a linking exception', files: ['libgit2-GPL-2.0-linking-exception'] },
      { name: 'libssh2', by: 'Sara Golemon, Daniel Stenberg and others', licence: 'BSD 3-clause', files: ['libssh2-BSD-3'] },
      { name: 'OpenSSL', by: 'The OpenSSL Project Authors', licence: 'Apache 2.0', files: ['Apache-2.0'] },
    ],
  },
  {
    title: 'Settings pages',
    items: [{ name: 'React, React Router, TanStack Query, cookie-es', by: 'Meta, Shopify, Tanner Linsley, Pooya Parsa and others', licence: 'MIT', files: ['web-MIT'] }],
  },
]
