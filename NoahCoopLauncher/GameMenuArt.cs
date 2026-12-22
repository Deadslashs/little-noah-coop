using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;

// Fixed layout of the Steam UI bundle, verified before using any offsets. Keep the
// game's fonts and textures local. The launcher never downloads or installs fonts.
internal sealed class GameMenuArt : IDisposable
{
    const string Bundle = "007f6ddb8055ea80";
    const string BundleHash = "F7383F398B01DE7C5E8F35EEFD5FA20A92565B8ACDBC5C8D63F858AE1060D6F4";
    const string CacheHash = "75C139F2020CFE642A24CD0C08AFE056AAB9875A4DFB194EC7492F05335F7C92";
    const int BlockSize = 131072;
    const int Humming = 3703492, Seurat = 5298688, Sky = Humming + Seurat;
    const int Portrait = Sky + 1036800, Menu = Portrait + 1048576, Logo = Menu + 4194304;
    const int CacheSize = Logo + 1048576;
    readonly byte[] data;
    readonly IntPtr[] fontData = new IntPtr[2];

    GameMenuArt(byte[] bytes) { data = bytes; }

    internal static GameMenuArt Load(string root, string cacheFolder)
    {
        string source = Path.Combine(root, "LittleNoah_Data", "StreamingAssets", Bundle);
        string cache = Path.Combine(cacheFolder, CacheHash + ".bin");
        try
        {
            if (new FileInfo(cache).Length == CacheSize)
            {
                byte[] saved = File.ReadAllBytes(cache);
                if (Valid(saved)) return new GameMenuArt(saved);
            }
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }

        byte[] bytes;
        try
        {
            using (var stream = File.OpenRead(source))
            using (var hash = SHA256.Create())
            {
                if (stream.Length != 69330190 || Hex(hash.ComputeHash(stream)) != BundleHash) return null;
                bytes = ReadMenu(stream);
            }
            if (!Valid(bytes)) return null;
        }
        catch (IOException) { return null; }
        catch (UnauthorizedAccessException) { return null; }

        // Losing a cache race or lacking write access must not change the design.
        string temp = Path.Combine(cacheFolder, Path.GetRandomFileName());
        try
        {
            Directory.CreateDirectory(cacheFolder);
            try
            {
                File.WriteAllBytes(temp, bytes);
                if (File.Exists(cache)) File.Replace(temp, cache, null);
                else File.Move(temp, cache);
            }
            finally { if (File.Exists(temp)) File.Delete(temp); }
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
        return new GameMenuArt(bytes);
    }

    static string Hex(byte[] b) { return BitConverter.ToString(b).Replace("-", ""); }
    static bool Valid(byte[] bytes)
    {
        using (var hash = SHA256.Create()) return bytes.Length == CacheSize && Hex(hash.ComputeHash(bytes)) == CacheHash;
    }

    // UnityFS version 8. Only unpack blocks containing the two OpenType fonts
    // and four texture regions. All offsets below refer to uncompressed bytes.
    static byte[] ReadMenu(Stream input)
    {
        var reader = new BinaryReader(input);
        input.Position = 64;
        byte[] table = Expand(reader.ReadBytes(5924), 14353);
        var output = new byte[CacheSize];
        int block = 0, destination = 0;
        long position = 6000;
        int[] offsets = { 13821064, 18391428, 59056248, 115666888, 133664552, 181469112 };
        int[] ends = { Humming, Sky, Portrait, Menu, Logo, CacheSize };
        for (int part = 0; part < offsets.Length; part++)
        {
            int at = offsets[part];
            while (destination < ends[part])
            {
                int index = 24 + block * 10;
                int size = table[index+1] << 16 | table[index+2] << 8 | table[index+3];
                if (block == at / BlockSize)
                {
                    input.Position = position;
                    byte[] decoded = Expand(reader.ReadBytes(size), BlockSize);
                    int count = Math.Min(ends[part] - destination, BlockSize - at % BlockSize);
                    Buffer.BlockCopy(decoded, at % BlockSize, output, destination, count);
                    destination += count;
                    at += count;
                }
                position += size;
                block++;
            }
        }
        return output;
    }

    // Raw LZ4 blocks from the verified bundle. Match copies can overlap.
    static int Length(byte[] src, ref int i, int value)
    {
        if (value == 15)
        {
            int extra;
            do { extra = src[i++]; value += extra; } while (extra == 255);
        }
        return value;
    }

    static byte[] Expand(byte[] src, int size)
    {
        byte[] dst = new byte[size];
        int i = 0, j = 0;
        while (i < src.Length)
        {
            int token = src[i++];
            int literal = Length(src, ref i, token >> 4);
            Buffer.BlockCopy(src, i, dst, j, literal);
            i += literal; j += literal;
            if (i == src.Length) break;
            int distance = src[i] | src[i+1] << 8;
            i += 2;
            int count = Length(src, ref i, token & 15) + 4;
            for (int end = j + count; j < end; j++) dst[j] = dst[j-distance];
        }
        if (j != size) throw new IOException("Incomplete menu block.");
        return dst;
    }

    internal void AddFonts(PrivateFontCollection collection)
    {
        for (int i = 0; i < 2; i++)
        {
            int size = i == 0 ? Humming : Seurat;
            fontData[i] = Marshal.AllocHGlobal(size);
            Marshal.Copy(data, i == 0 ? 0 : Humming, fontData[i], size);
            collection.AddMemoryFont(fontData[i], size);
        }
    }

    public void Dispose()
    {
        for (int i = 0; i < fontData.Length; i++)
            if (fontData[i] != IntPtr.Zero) { Marshal.FreeHGlobal(fontData[i]); fontData[i] = IntPtr.Zero; }
    }

    internal Bitmap Image(string name)
    {
        switch (name)
        {
            case "still008.png": return Decode(Sky, 1920, 0, 0, 1920, 1080);
            case "UI_portrait_noa_smile.png": return Decode(Portrait, 1024, 0, 0, 1024, 1024);
            case "UI_titlelogo_en.png": return Decode(Logo, 1024, 0, 346, 886, 305);
            case "UI_tab_normal.png": return Decode(Menu, 2048, 1340, 0, 304, 95);
            case "UI_tab_selected.png": return Decode(Menu, 2048, 892, 668, 304, 95);
            case "UI_bg_dialog_a00_0.png": return Decode(Menu, 2048, 439, 1295, 149, 268);
            case "UI_bg_dialog_a00_2.png": return Decode(Menu, 2048, 0, 1267, 191, 268);
            case "UI_bg_dialog_a00_4.png": return Decode(Menu, 2048, 439, 1019, 150, 268);
            default: throw new ArgumentException("Unknown menu sprite", "name");
        }
    }

    // Unity stores these BC1 (sky) and BC3 (UI) textures bottom-up in 4x4 blocks.
    Bitmap Decode(int start, int stride, int x, int y, int width, int height)
    {
        int[] pixels = new int[width * height], colors = new int[4], alpha = new int[8];
        bool bc3 = start != Sky;
        for (int by = y & ~3; by < y + height; by += 4)
        for (int bx = x & ~3; bx < x + width; bx += 4)
        {
            int p = start + (by / 4 * (stride / 4) + bx / 4) * (bc3 ? 16 : 8);
            ulong opacity = 0;
            if (bc3)
            {
                alpha[0] = data[p]; alpha[1] = data[p+1];
                int n = alpha[0] > alpha[1] ? 7 : 5;
                alpha[6] = 0; alpha[7] = 255;
                for (int k = 1; k < n; k++) alpha[k+1] = ((n-k)*alpha[0] + k*alpha[1])/n;
                opacity = BitConverter.ToUInt64(data,p) >> 16;
                p += 8;
            }
            int a = BitConverter.ToUInt16(data,p), b = BitConverter.ToUInt16(data,p+2);
            colors[0] = Rgb(a); colors[1] = Rgb(b);
            bool four = bc3 || a > b;
            colors[2] = four ? Mix(colors[0],colors[1]) : ((colors[0] & colors[1]) + (((colors[0]^colors[1]) & 0xfefefe) >> 1));
            colors[3] = four ? Mix(colors[1],colors[0]) : 0;
            uint indices = BitConverter.ToUInt32(data,p+4);
            for (int k = 0; k < 16; k++, indices >>= 2, opacity >>= 3)
            {
                int col = bx + k%4 - x, row = by + k/4 - y;
                if ((uint)col >= width || (uint)row >= height) continue;
                int value = bc3 ? alpha[opacity & 7] : 255;
                pixels[(height-1-row)*width + col] = (value << 24) | colors[indices & 3];
            }
        }
        var bitmap = new Bitmap(width, height, PixelFormat.Format32bppArgb);
        var bits = bitmap.LockBits(new Rectangle(0,0,width,height), ImageLockMode.WriteOnly, bitmap.PixelFormat);
        try { Marshal.Copy(pixels, 0, bits.Scan0, pixels.Length); }
        finally { bitmap.UnlockBits(bits); }
        return bitmap;
    }

    static int Rgb(int v)
    {
        int r = v >> 11, g = v >> 5 & 63, b = v & 31;
        return ((r << 3 | r >> 2) << 16) | ((g << 2 | g >> 4) << 8) | (b << 3 | b >> 2);
    }
    static int Mix(int a, int b)
    {
        return (((2*(a>>16)+(b>>16))/3) << 16) | (((2*(a>>8&255)+(b>>8&255))/3) << 8) | (2*(a&255)+(b&255))/3;
    }
}
