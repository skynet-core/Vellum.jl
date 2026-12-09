# First-frame codec fixture

FFmpeg 9.1 generated `codec-first-frame.png` from two 2×2 RGB8 PPM images. The first is opaque red and the second is opaque blue. The default PNG image is the first animation frame. [PNG animation specification](https://www.w3.org/TR/png-3/)

```sh
ffmpeg -framerate 4 -i frame%d.ppm -f apng -pix_fmt rgb24 -plays 0 codec-first-frame.png
```
