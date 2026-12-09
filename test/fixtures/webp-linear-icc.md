# Linear RGB WebP fixture

`webp-linear-icc.webp` is a lossless 2×2 RGBA WebP. Its synthetic RGB monitor profile has a D65 white point, sRGB primaries and identity tone curves. The profile was created with LittleCMS `cmsCreateRGBProfile` and embedded with ImageMagick. The straight RGB rows are (64,128,192), (128,64,0), then (0,255,64), (12,188,121). The corresponding alpha values are 255, 128, 255 and 0.

ImageMagick converted the tagged fixture to an sRGB profile using relative colorimetric intent. Its straight sRGB reference is (137,188,225,255), (188,137,0,128), (0,255,137,255), (0,0,0,0). The test checks the corresponding premultiplied RGB with a one-byte tolerance and requires exact alpha.
