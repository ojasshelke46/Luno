# Third-party notices

Luno includes software from the projects below. Their licenses require the
notices to travel with any copy of Luno, including release builds.

## Clicky (open-source edition)

Luno started from the MIT-licensed open-source Clicky codebase:
https://github.com/farzaa/clicky (snapshot from commit `e71105c`).

Luno is not affiliated with or endorsed by Clicky or HeyClicky. Clicky's
branding, analytics keys, backend URLs, sounds, images and videos were
removed when the code was imported.

```
MIT License

Copyright (c) 2026 Farza

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Space Grotesk

Luno's heading typeface, bundled as `Luno/Fonts/SpaceGrotesk-Variable.ttf`.
Copyright 2020 The Space Grotesk Project Authors
(https://github.com/floriankarsten/space-grotesk). Licensed under the SIL Open
Font License, Version 1.1. The full licence ships next to the font as
`Luno/Fonts/OFL-SpaceGrotesk.txt`.

## Inter

Luno's text typeface, bundled as `Luno/Fonts/Inter-Variable.ttf`.
Copyright 2020 The Inter Project Authors (https://github.com/rsms/inter).
Licensed under the SIL Open Font License, Version 1.1. The full licence ships
next to the font as `Luno/Fonts/OFL-Inter.txt`.

## WeSpeaker ResNet34 speaker embedding

Luno's "only my voice" check, bundled as `Luno/Voice/WeSpeakerResNet34.mlpackage`.
The weights are `pyannote/wespeaker-voxceleb-resnet34-LM`
(https://huggingface.co/pyannote/wespeaker-voxceleb-resnet34-LM), a pyannote.audio
wrapper by Hervé Bredin around the WeSpeaker `wespeaker-voxceleb-resnet34-LM`
model (https://github.com/wenet-e2e/wespeaker) by the WeSpeaker authors, trained
on VoxCeleb. Licensed under Creative Commons Attribution 4.0 International
(https://creativecommons.org/licenses/by/4.0/). Changes: converted to Core ML
(16-bit weights), with the network written out from the published ResNet34
architecture; the outputs match the original to a cosine similarity of 0.9999.
Luno runs it only on the user's Mac; no audio or voiceprint leaves it.

## Mermaid

Luno's generated diagrams are drawn offline by Mermaid 12.4.1
(https://github.com/mermaid-js/mermaid), bundled unchanged as
`Luno/Diagrams/mermaid.min.js` (SHA-256 9b5293fd4b93ee841010d1089147c585d2a29a7f9605070d2a0d8d3c32f90820).

The MIT License (MIT)

Copyright (c) 2014 - 2022 Knut Sveidqvist

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

The bundled build also carries the notices of its own dependencies in its
header comments (all MIT or similarly permissive).
