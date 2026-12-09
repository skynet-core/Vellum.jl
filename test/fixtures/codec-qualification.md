# Independent codec qualification fixtures

ImageMagick 7.1.2-36 encoded the files in `codecs/`. The qualification tests use the source samples and the expected transformations as their pixel reference.

| File | Source and encoding |
| --- | --- |
| `rgba16.png` | 2×2 RGBA16 PAM with samples (65535,32768,0,32768), (0,65535,32768,65535), (65535,0,65535,0), and (0,257,514,65535). PNG uses color type 6 with metadata stripped. |
| `oriented.jpg` | 16×8 grayscale PGM with values 60 in the left half and 190 in the right half. ImageMagick encoded quality 92. A big-endian EXIF APP1 segment declares orientation 6. |
| `profile.png`, `profile.jpg` | Independent PNG and JPEG encodings with the synthetic linear RGB profile described in [the WebP fixture notes](webp-linear-icc.md). They test explicit rejection by the bounded PNG and JPEG profiles. |
| `colors.bmp`, `colors.ppm`, `colors.qoi` | 2×2 source RGB with opaque red, green, blue, and (64,128,192) in row order. The BMP is V3 and the PPM is binary P6. |
| `alpha.bmp`, `alpha.qoi` | The same straight RGBA swatches as [the WebP fixture](webp-linear-icc.md) before color conversion. The BMP uses V5 with explicit RGBA masks. |
| `animation.gif` | Two 3×2 canvases, red with a 7-centisecond delay and blue with a 13-centisecond delay. Disposal is keep then background. ImageMagick's three presentations produce an encoded loop field of two. |

The WebP checks use separate, independently encoded VP8 and composited animation fixtures in `test/images.jl` and the [tagged WebP fixture](webp-linear-icc.md).
