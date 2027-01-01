# Karşılaştırma penceresi (T-7.11): Festivo içermeyen, sürekli çizim yapan boş bir WPF penceresi. Kendi kendine kapanır.
param([int]$Seconds = 60, [double]$Left = 200)
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
$w = [Windows.Markup.XamlReader]::Parse(@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Title="Bos pencere" Width="1180" Height="760" WindowStartupLocation="Manual" Top="100" ShowActivated="False" Background="#101828">
  <StackPanel><TextBlock Text="Bos pencere" Foreground="White" FontSize="28" Margin="20"/><Button Content="Dugme" Width="160" Height="40"/>
    <Rectangle Width="220" Height="220" Fill="Crimson" RenderTransformOrigin="0.5,0.5" Margin="60"><Rectangle.RenderTransform><RotateTransform/></Rectangle.RenderTransform>
      <Rectangle.Triggers><EventTrigger RoutedEvent="Rectangle.Loaded"><BeginStoryboard><Storyboard><DoubleAnimation Storyboard.TargetProperty="(UIElement.RenderTransform).(RotateTransform.Angle)" From="0" To="360" Duration="0:0:3" RepeatBehavior="Forever"/></Storyboard></BeginStoryboard></EventTrigger></Rectangle.Triggers></Rectangle></StackPanel>
</Window>
'@)
$w.Left = $Left
$t = [Windows.Threading.DispatcherTimer]::new(); $t.Interval = [TimeSpan]::FromSeconds($Seconds); $t.Add_Tick({ $w.Close() }); $t.Start()
[void]$w.ShowDialog()
