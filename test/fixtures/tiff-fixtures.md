# TIFF fixtures

ImageMagick 7.1.2-36 encoded the source PPM, PAM and PGM swatches. LibTIFF 4.7.2 assembled and converted the directories. The tests use the original swatch colors and the TIFF orientation transform as their reference.

- `pages-packbits.tiff` is big-endian with PackBits and one row per strip. Page 1 is a 2×1 RGB row of red and green. Page 2 is a 3×2 straight-alpha RGBA image with orientation 6. Its rows are red at alpha 128, opaque green, transparent white, then opaque blue, magenta at alpha 64 and opaque black.
- `pages-uncompressed.tiff` was written by `tiffcp -L -r 1 -c none` from the PackBits file.
- `page-gray16.tiff` is big-endian with one uncompressed 16-bit grayscale row of 0, 32768 and 65535.

The multipage files contain no explicit color calibration tags. Their page numbers, dimensions, strip counts, orientation and alpha can be inspected with `tiffinfo`.
