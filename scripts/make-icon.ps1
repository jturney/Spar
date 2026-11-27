# Draws a Windows app icon: a Segoe Fluent Icons glyph in white on a rounded square of the accent
# color, as scripts/make-icon.swift draws an SF Symbol for macOS. Used by
# scripts/package-windows.ps1.
#
#   pwsh scripts/make-icon.ps1 <glyph> <output folder>
#
# The glyph is the font's code point in hex, such as E753 for Cloud; Microsoft's "Segoe Fluent
# Icons font" page lists them. The folder gets icon.ico, at every size Windows shows an app's icon,
# and icon.png, at 256 pixels. Windows 10, which lacks Segoe Fluent Icons, draws from Segoe MDL2
# Assets, which has most of the same glyphs at the same code points.

param(
    [Parameter(Mandatory = $true, Position = 0)][string]$Glyph,
    [Parameter(Mandatory = $true, Position = 1)][string]$Out
)

$ErrorActionPreference = 'Stop'

# System.Drawing is whole on Windows PowerShell and split across several assemblies on PowerShell
# 7; from PowerShell 7 the script runs itself on the former, which every Windows has.
if ($PSVersionTable.PSEdition -eq 'Core') {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath $Glyph $Out
    exit $LASTEXITCODE
}

Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;

public static class SparIcon {
    // The accent color token's light value, --spar-color-accent, and the deeper blue it fades to,
    // as on macOS.
    static readonly Color Accent = Color.FromArgb(0x25, 0x63, 0xEB);
    static readonly Color Deeper = Color.FromArgb(0x1E, 0x40, 0xAF);

    // The sizes Windows draws an app's icon at, from the title bar at 100% to the Start menu's
    // large tiles at 200% and Explorer's extra large view.
    static readonly int[] Sizes = { 16, 20, 24, 32, 40, 48, 64, 256 };

    public static void Write(string glyph, string folder) {
        string font = Font();
        var images = new List<byte[]>();
        foreach (int size in Sizes) {
            using (Bitmap bitmap = Draw(size, glyph, font)) {
                // Windows reads the largest size as PNG, and the others as bitmaps, which every
                // part of Windows draws.
                images.Add(size == 256 ? Png(bitmap) : Dib(bitmap));
                if (size == 256) {
                    bitmap.Save(Path.Combine(folder, "icon.png"), ImageFormat.Png);
                }
            }
        }
        using (var file = new BinaryWriter(File.Create(Path.Combine(folder, "icon.ico")))) {
            file.Write((ushort)0);
            file.Write((ushort)1);
            file.Write((ushort)Sizes.Length);
            int offset = 6 + 16 * Sizes.Length;
            for (int i = 0; i < Sizes.Length; i++) {
                file.Write((byte)(Sizes[i] % 256));
                file.Write((byte)(Sizes[i] % 256));
                file.Write((byte)0);
                file.Write((byte)0);
                file.Write((ushort)1);
                file.Write((ushort)32);
                file.Write(images[i].Length);
                file.Write(offset);
                offset += images[i].Length;
            }
            foreach (byte[] image in images) {
                file.Write(image);
            }
        }
    }

    static string Font() {
        foreach (string name in new[] { "Segoe Fluent Icons", "Segoe MDL2 Assets" }) {
            using (var fonts = new System.Drawing.Text.InstalledFontCollection()) {
                foreach (FontFamily family in fonts.Families) {
                    if (family.Name == name) {
                        return name;
                    }
                }
            }
        }
        throw new InvalidOperationException(
            "neither Segoe Fluent Icons nor Segoe MDL2 Assets is installed");
    }

    static Bitmap Draw(int size, string glyph, string font) {
        var bitmap = new Bitmap(size, size, PixelFormat.Format32bppArgb);
        using (Graphics graphics = Graphics.FromImage(bitmap)) {
            graphics.SmoothingMode = SmoothingMode.AntiAlias;
            graphics.PixelOffsetMode = PixelOffsetMode.HighQuality;
            graphics.Clear(Color.Transparent);
            // Windows icons fill more of their square than macOS's; the smallest keep a
            // half-pixel edge so the corners stay round.
            float inset = size / 32f;
            float side = size - 2 * inset;
            float radius = size * 0.22f;
            using (GraphicsPath shape = Rounded(new RectangleF(inset, inset, side, side), radius))
            using (var fill = new LinearGradientBrush(
                new PointF(0, inset), new PointF(0, size - inset), Accent, Deeper)) {
                graphics.FillPath(fill, shape);
            }
            using (var family = new FontFamily(font))
            using (var path = new GraphicsPath()) {
                path.AddString(
                    glyph, family, 0, size, new PointF(0, 0), StringFormat.GenericTypographic);
                RectangleF bounds = path.GetBounds();
                if (bounds.Width <= 0 || bounds.Height <= 0) {
                    throw new InvalidOperationException(font + " has no glyph there");
                }
                // The glyph's longer side is half the icon, a little more at the smallest sizes
                // so it stays legible, centered by its drawn bounds.
                float target = size * (size <= 24 ? 0.58f : 0.5f);
                float scale = target / Math.Max(bounds.Width, bounds.Height);
                using (var transform = new Matrix()) {
                    transform.Translate(size / 2f, size / 2f);
                    transform.Scale(scale, scale);
                    transform.Translate(
                        -(bounds.X + bounds.Width / 2), -(bounds.Y + bounds.Height / 2));
                    path.Transform(transform);
                }
                graphics.FillPath(Brushes.White, path);
            }
        }
        return bitmap;
    }

    static GraphicsPath Rounded(RectangleF rect, float radius) {
        float d = radius * 2;
        var path = new GraphicsPath();
        path.AddArc(rect.X, rect.Y, d, d, 180, 90);
        path.AddArc(rect.Right - d, rect.Y, d, d, 270, 90);
        path.AddArc(rect.Right - d, rect.Bottom - d, d, d, 0, 90);
        path.AddArc(rect.X, rect.Bottom - d, d, d, 90, 90);
        path.CloseFigure();
        return path;
    }

    static byte[] Png(Bitmap bitmap) {
        using (var stream = new MemoryStream()) {
            bitmap.Save(stream, ImageFormat.Png);
            return stream.ToArray();
        }
    }

    // An icon's bitmap: a BITMAPINFOHEADER of twice the height, the BGRA rows bottom up, and an
    // empty AND mask, since the alpha channel carries the shape.
    static byte[] Dib(Bitmap bitmap) {
        int size = bitmap.Width;
        int maskRow = (size + 31) / 32 * 4;
        BitmapData data = bitmap.LockBits(
            new Rectangle(0, 0, size, size), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        var pixels = new byte[size * size * 4];
        try {
            for (int y = 0; y < size; y++) {
                var row = new IntPtr(data.Scan0.ToInt64() + (long)(size - 1 - y) * data.Stride);
                Marshal.Copy(row, pixels, y * size * 4, size * 4);
            }
        } finally {
            bitmap.UnlockBits(data);
        }
        using (var stream = new MemoryStream())
        using (var writer = new BinaryWriter(stream)) {
            writer.Write(40);
            writer.Write(size);
            writer.Write(size * 2);
            writer.Write((ushort)1);
            writer.Write((ushort)32);
            writer.Write(0);
            writer.Write(pixels.Length + maskRow * size);
            writer.Write(0);
            writer.Write(0);
            writer.Write(0);
            writer.Write(0);
            writer.Write(pixels);
            writer.Write(new byte[maskRow * size]);
            writer.Flush();
            return stream.ToArray();
        }
    }
}
'@

$code = [Convert]::ToInt32($Glyph, 16)
New-Item -ItemType Directory -Force -Path $Out | Out-Null
[SparIcon]::Write([string][char]$code, (Resolve-Path $Out).Path)
