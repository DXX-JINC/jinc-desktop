using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;

namespace Jinc.Settings;

public sealed partial class MainWindow
{
    private sealed record Rendered(int W, int H, byte[] Pixels)
    {
        public ImageBrush Brush()
        {
            var bmp = new WriteableBitmap(W, H);
            using (var stream = bmp.PixelBuffer.AsStream()) stream.Write(Pixels, 0, Pixels.Length);
            bmp.Invalidate();
            return new ImageBrush { ImageSource = bmp, Stretch = Stretch.Fill };
        }
    }

    private static Style StyleOf(string key) => (Style)Application.Current.Resources[key];

    private static TextBlock Text(string text, string style, double? size = null)
    {
        var t = new TextBlock { Text = text, Style = StyleOf(style) };
        if (size is double s) t.FontSize = s;
        return t;
    }
}
