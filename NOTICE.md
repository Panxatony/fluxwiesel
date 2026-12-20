# Third-party notices

Fluxwiesel is licensed under the GNU General Public License, version 2 (see [LICENSE](LICENSE)).
The [README](README.md#origins-and-sources) lists where each part comes from. This file holds
the notices that the licences of those sources require.

## FluxEngine

Substantial parts of `Sources/FluxCore` are a port of
[FluxEngine](https://github.com/davidgiven/fluxengine) to Swift.

> © 2022 The FluxEngine Authors (mostly David Given). Licensed under the GPL 2.0, this version
> only.

## SAMdisk

The PLL in `Sources/FluxCore/Codec.swift` goes back to `FluxDecoder.cpp` from
[SAMdisk](https://github.com/simonowen/samdisk), by way of the version in FluxEngine.

```
Copyright (c) 2002-2020 Simon Owen, https://simonowen.com

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

## Greaseweazle host tools

The protocol in `Sources/FluxHardware` follows the
[Greaseweazle host tools](https://github.com/keirf/greaseweazle) by Keir Fraser, which are
released into the public domain (Unlicense). No code was taken from them.
