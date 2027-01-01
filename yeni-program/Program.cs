// Karşılaştırma programı (T-7.11): sürekli çizim yapan boş pencere. YeniProgram.exe [saniye] [sol] [yuk: kaç iş parçacığı sürekli hesap yapsın]
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;
using System.Windows.Threading;

static class Program
{
    [STAThread]
    static void Main(string[] args)
    {
        var turn = new RotateTransform();
        var panel = new StackPanel();
        panel.Children.Add(new TextBlock { Text = "Bos pencere", Foreground = Brushes.White, FontSize = 28, Margin = new Thickness(20) });
        panel.Children.Add(new Button { Content = "Dugme", Width = 160, Height = 40 });
        panel.Children.Add(new Rectangle { Width = 220, Height = 220, Fill = Brushes.Crimson, Margin = new Thickness(60), RenderTransform = turn, RenderTransformOrigin = new Point(.5, .5) });
        var w = new Window { Title = "Bos pencere", Width = 1180, Height = 760, Top = 100, Left = args.Length > 1 ? double.Parse(args[1]) : 200, WindowStartupLocation = WindowStartupLocation.Manual, ShowActivated = false, Background = new SolidColorBrush(Color.FromRgb(16, 24, 40)), Content = panel };
        w.Loaded += (_, _) => turn.BeginAnimation(RotateTransform.AngleProperty, new DoubleAnimation(0, 360, TimeSpan.FromSeconds(3)) { RepeatBehavior = RepeatBehavior.Forever });
        var t = new DispatcherTimer { Interval = TimeSpan.FromSeconds(args.Length > 0 ? int.Parse(args[0]) : 60) };
        t.Tick += (_, _) => w.Close();
        t.Start();
        for (var i = args.Length > 2 ? int.Parse(args[2]) : 0; i > 0; i--)
            new Thread(() => { double x = 1; while (true) x = Math.Sin(x) + Math.Sqrt(x * x + 1); }) { IsBackground = true }.Start();
        new Application().Run(w);
    }
}
