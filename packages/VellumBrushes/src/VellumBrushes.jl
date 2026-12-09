"""
    VellumBrushes

Edit pressure-sensitive paint layers and retain their tile checkpoints for
undo and redo. Publish immutable paint through Vellum's raster tile APIs.
"""
module VellumBrushes

using Vellum.Brushes: ImageTiles, RgbaTile, TileKey, PaintTile, PointerSample, RoundBrush,
                     TilePatch, StrokeCommand, StrokeTile, WorkTile, ActiveStroke, PaintLayer

export PointerSample, RoundBrush, PaintLayer, begin_stroke!, append_samples!,
       commit_stroke!, cancel_stroke!, undo!, redo!, paint_revision, paint_usage

include("operations.jl")

end
