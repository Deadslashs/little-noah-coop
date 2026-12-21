using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Drawing.Text;
using System.Windows.Forms;

// Optional local game artwork. No game files or fonts are included in the package.
internal sealed class LauncherTheme : IDisposable
{
    internal static readonly Color Ink = Color.FromArgb(73, 54, 50);
    internal static readonly Color Paper = Color.FromArgb(255, 248, 232);
    internal static readonly Color Link = Color.FromArgb(124, 61, 26);
    readonly string folder;
    readonly Image normal, selected;
    readonly Font heading, body;
    readonly PrivateFontCollection fonts = new PrivateFontCollection();
    internal readonly Font Title;

    Font LocalFont(string file, string family, float size, FontStyle fallback)
    {
        string path = Path.Combine(folder, file);
        if (File.Exists(path))
        {
            try
            {
                fonts.AddFontFile(path);
                foreach (var face in fonts.Families)
                    if (face.Name == family) return new Font(face, size, FontStyle.Regular, GraphicsUnit.Pixel);
            }
            catch (ArgumentException) { }
            catch (IOException) { }
        }
        return new Font("Segoe UI", size, fallback, GraphicsUnit.Pixel);
    }

    internal LauncherTheme(Form form, string root)
    {
        string testArt = ModInstall.TestRoot ? Environment.GetEnvironmentVariable("NOAH_TEST_ART") : null;
        folder = String.IsNullOrEmpty(testArt) ? Path.Combine(root, "docs", "roadmap-local") : testArt;
        var build = new DirectoryInfo(root);
        if (!Directory.Exists(folder) && build.Name == "bin" && build.Parent != null &&
            build.Parent.Name == "NoahCoopLauncher" && build.Parent.Parent != null)
            folder = Path.Combine(build.Parent.Parent.FullName, "docs", "roadmap-local");
        normal = Art("UI_tab_normal.png");
        selected = Art("UI_tab_selected.png");
        heading = LocalFont("FOT-HummingStd-E.otf", "FOT-Humming Std E", 19, FontStyle.Bold);
        body = LocalFont("FOT-SeuratCapiePro-B.otf", "FOT-SeuratCapie Pro B", 14, FontStyle.Regular);
        Title = new Font(heading.FontFamily, 26, heading.Style, GraphicsUnit.Pixel);
        form.Font = body;
        form.ForeColor = Ink;
        form.BackColor = Paper;
        var background = Background(form.ClientSize);
        form.BackgroundImage = background;
        form.BackgroundImageLayout = ImageLayout.None;
        form.Disposed += (s,e) => { background.Dispose(); Dispose(); };
    }

    Image Art(string name) { return Launcher.Artwork(folder, name); }

    static void Cover(Graphics g, Image image, Rectangle box)
    {
        if (image == null) return;
        float scale = Math.Max((float)box.Width / image.Width, (float)box.Height / image.Height);
        float w = image.Width * scale, h = image.Height * scale;
        g.DrawImage(image, box.X + (box.Width-w)/2, box.Y + (box.Height-h)/2, w, h);
    }

    Bitmap Background(Size size)
    {
        var result = new Bitmap(size.Width, size.Height);
        string steam = null;
        try { steam = Microsoft.Win32.Registry.GetValue(@"HKEY_CURRENT_USER\Software\Valve\Steam","SteamPath","") as string; }
        catch (System.Security.SecurityException) { }
        catch (UnauthorizedAccessException) { }
        string cache = Path.Combine(steam ?? "", "appcache", "librarycache", "1883260");
        using (var g = Graphics.FromImage(result))
        using (var sky = Art("still008.png") ?? Launcher.Artwork(cache, "library_hero.jpg"))
        using (var logo = Art("UI_titlelogo_en.png") ?? Launcher.Artwork(cache, "logo.png"))
        using (var noah = Art("UI_portrait_noa_smile.png"))
        using (var left = Art("UI_bg_dialog_a00_0.png"))
        using (var right = Art("UI_bg_dialog_a00_4.png"))
        using (var edge = Art("UI_bg_dialog_a00_2.png"))
        using (var shade = new LinearGradientBrush(new Rectangle(Point.Empty, size),
            Color.FromArgb(150,20,35,63), Color.FromArgb(30,20,35,63), 0f))
        {
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.Clear(Color.FromArgb(76,106,117));
            Cover(g, sky, new Rectangle(Point.Empty, size));
            g.FillRectangle(shade, 0, 0, size.Width, size.Height);
            if (noah != null)
            {
                g.SetClip(new Rectangle(0, 0, size.Width, 171));
                g.DrawImage(noah, 351, -53, 376, 376);
                g.ResetClip();
            }
            if (logo != null)
            {
                float scale = Math.Min(360f/logo.Width, 150f/logo.Height);
                g.DrawImage(logo, 34, 18, scale*logo.Width, scale*logo.Height);
            }
            else using (var f = new Font("Georgia", 31, FontStyle.Bold))
                g.DrawString("Little Noah", f, Brushes.Wheat, 44, 48);
            var box = new Rectangle(18, 164, 694, 356);
            using (var gold = new SolidBrush(Color.FromArgb(196,167,118)))
                g.FillRectangle(gold, box.X+8, box.Y+5, box.Width-16, box.Height-10);
            g.FillRectangle(Brushes.White, box.X+12, box.Y+11, box.Width-24, box.Height-22);
            if (left != null && right != null && edge != null)
            {
                // Continue the original trim between the corners and the central ornament.
                g.DrawImage(edge, new Rectangle(box.Left+81,box.Top,box.Width-162,55),5,0,4,100,GraphicsUnit.Pixel);
                g.DrawImage(edge, new Rectangle(box.Left+81,box.Bottom-55,box.Width-162,55),5,168,4,100,GraphicsUnit.Pixel);
                foreach (var part in new[] { left, right, edge })
                {
                    int x = part == left ? box.Left : part == right ? box.Right-82 : box.Left+295;
                    int w = part == edge ? 104 : 82;
                    g.DrawImage(part, new Rectangle(x,box.Top,w,55),0,0,part.Width,100,GraphicsUnit.Pixel);
                    g.DrawImage(part, new Rectangle(x,box.Bottom-55,w,55),0,168,part.Width,100,GraphicsUnit.Pixel);
                    if (part != edge) g.DrawImage(part, new Rectangle(x,box.Top+55,w,box.Height-110),0,100,part.Width,68,GraphicsUnit.Pixel);
                }
            }
            using (var border = new Pen(Color.FromArgb(189,151,96),2))
                g.DrawRectangle(border, 56, 282, 618, 43);
            using (var fill = new SolidBrush(Paper)) g.FillRectangle(fill,57,283,616,41);
            using (var line = new Pen(Color.FromArgb(222,199,164))) g.DrawLine(line,56,413,674,413);
        }
        return result;
    }

    internal Button ActionButton(string text, string name, int x, int y, int width, int height, bool primary)
    {
        var b = new Button { Text=text, Name=name, Bounds=new Rectangle(x,y,width,height), Cursor=Cursors.Hand,
            FlatStyle=FlatStyle.Flat, ForeColor=Color.White, BackColor=Color.White, Font=height>=50 ? heading : body };
        b.FlatAppearance.BorderSize=0;
        b.FlatAppearance.MouseOverBackColor=b.FlatAppearance.MouseDownBackColor=Color.White;
        bool hover=false;
        b.MouseEnter += (s,e) => { hover=true; b.Invalidate(); };
        b.MouseLeave += (s,e) => { hover=false; b.Invalidate(); };
        b.Paint += (s,e) =>
        {
            Graphics g=e.Graphics;
            g.Clear(Color.White);
            bool active=b.Enabled && (primary || hover);
            var sprite=active ? selected : normal;
            if (sprite != null)
            {
                int side=Math.Min(width/4, height*68/95);
                g.InterpolationMode=InterpolationMode.HighQualityBicubic;
                g.DrawImage(sprite,new Rectangle(0,0,side,height),0,0,68,95,GraphicsUnit.Pixel);
                g.DrawImage(sprite,new Rectangle(side,0,width-2*side,height),68,0,168,95,GraphicsUnit.Pixel);
                g.DrawImage(sprite,new Rectangle(width-side,0,side,height),236,0,68,95,GraphicsUnit.Pixel);
            }
            else using (var brush=new SolidBrush(active ? Color.Wheat : Ink)) g.FillRectangle(brush,b.ClientRectangle);
            var rect=new RectangleF(0,0,width,height);
            g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
            using (var format = new StringFormat { Alignment=StringAlignment.Center, LineAlignment=StringAlignment.Center })
            using (var brush = new SolidBrush(!b.Enabled ? Color.Silver : active ? Ink : Color.White))
            {
                if (!active) g.DrawString(text,b.Font,Brushes.Black,rect,format);
                rect.Offset(0,-2);
                g.DrawString(text,b.Font,brush,rect,format);
            }
            if (b.Focused) ControlPaint.DrawFocusRectangle(g,Rectangle.Inflate(b.ClientRectangle,-12,-6));
        };
        return b;
    }

    internal static DialogResult Show(Form dialog, Form owner)
    {
        dialog.BackColor=Paper;
        dialog.ForeColor=Ink;
        foreach (Control c in dialog.Controls)
        {
            var b=c as Button;
            if (b==null) continue;
            b.FlatStyle=FlatStyle.Flat;
            b.FlatAppearance.BorderColor=Color.FromArgb(177,137,83);
            b.BackColor=b.DialogResult==DialogResult.Cancel ? Color.White : Ink;
            b.ForeColor=b.DialogResult==DialogResult.Cancel ? Ink : Color.White;
            b.FlatAppearance.MouseOverBackColor=b.DialogResult==DialogResult.Cancel ? Color.Wheat : Link;
        }
        return dialog.ShowDialog(owner);
    }

    public void Dispose()
    {
        if (normal!=null) normal.Dispose();
        if (selected!=null) selected.Dispose();
        Title.Dispose(); heading.Dispose(); body.Dispose();
        fonts.Dispose();
    }
}
