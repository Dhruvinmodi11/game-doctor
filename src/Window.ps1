# Window: the desktop interface. Slow work runs in a background runspace so the window stays responsive.
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$script:WindowXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Game Doctor" Width="1080" Height="700" MinWidth="820" MinHeight="520" WindowStartupLocation="CenterScreen"
        Background="#11161B" Foreground="#E6EBEF" FontFamily="Segoe UI" FontSize="14">
  <Window.Resources>
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="#E6EBEF"/><Setter Property="Background" Value="#26313A"/><Setter Property="Padding" Value="14,7"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="5" Padding="{TemplateBinding Padding}" BorderThickness="2" BorderBrush="Transparent"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.85"/></Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#E6EBEF"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Foreground" Value="#E6EBEF"/><Setter Property="Padding" Value="12,9"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="b" Background="Transparent" CornerRadius="5" Padding="{TemplateBinding Padding}"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#1E272F"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="b" Property="Background" Value="#1F4D45"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
  </Window.Resources>
  <Grid Background="#11161B">
    <Grid.ColumnDefinitions><ColumnDefinition Width="270"/><ColumnDefinition/></Grid.ColumnDefinitions>
    <Border Background="#171E24" Padding="16">
      <DockPanel>
        <TextBlock DockPanel.Dock="Top" Text="Game Doctor" FontSize="22" FontWeight="SemiBold"/>
        <TextBlock DockPanel.Dock="Top" Text="Pick a game, then check it." Foreground="#98A5B0" Margin="0,2,0,12"/>
        <StackPanel DockPanel.Dock="Bottom" Margin="0,12,0,0">
          <Button x:Name="Browse" Content="Choose another folder..."/>
          <Button x:Name="Undo" Content="Undo last change" Margin="0,8,0,0"/>
        </StackPanel>
        <ListBox x:Name="Games" Background="Transparent" BorderThickness="0" DisplayMemberPath="Name" ScrollViewer.HorizontalScrollBarVisibility="Disabled" AutomationProperties.Name="Games"/>
      </DockPanel>
    </Border>
    <DockPanel Grid.Column="1" Margin="24,18,24,0">
      <DockPanel DockPanel.Dock="Top" Margin="0,0,0,14">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="Check" Content="Check this game" Background="#1F8A70" IsEnabled="False"/>
          <Button x:Name="Watch" Content="Watch my session" Margin="8,0,0,0"/>
          <Button x:Name="Report" Content="Save report" Margin="8,0,0,0" IsEnabled="False"/>
        </StackPanel>
        <TextBlock x:Name="Heading" Text="No game selected" FontSize="19" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
      </DockPanel>
      <TextBlock x:Name="Status" DockPanel.Dock="Bottom" Margin="0,10,0,12" Foreground="#98A5B0" TextWrapping="Wrap" Text="Checks only read information. Nothing changes until you confirm a fix."/>
      <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="Cards" Margin="0,0,10,0"/></ScrollViewer>
    </DockPanel>
  </Grid>
</Window>
'@

function New-Text([string]$Text, [string]$Color = '#E6EBEF', [double]$Size = 14, [switch]$Bold) {
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = Get-SafeText $Text 1000
    $t.TextWrapping = 'Wrap'
    $t.Foreground = $Color
    $t.FontSize = $Size
    $t.Margin = '0,0,0,6'
    if ($Bold) { $t.FontWeight = 'SemiBold' }
    $t
}
function Add-Card([string]$Accent, [object[]]$Children) {
    $b = New-Object Windows.Controls.Border
    $b.Background = '#1A2229'; $b.BorderBrush = $Accent; $b.BorderThickness = '4,0,0,0'; $b.CornerRadius = '4'; $b.Padding = '16,13,16,9'; $b.Margin = '0,0,0,12'
    $p = New-Object Windows.Controls.StackPanel
    foreach ($c in $Children) { [void]$p.Children.Add($c) }
    $b.Child = $p
    [void]$script:ui.Cards.Children.Add($b)
}
function Set-Status([string]$Text) { $script:ui.Status.Text = Get-SafeText $Text 500 }

function Show-DiagnosisCards($d) {
    $script:ui.Cards.Children.Clear()
    $script:diag = $d
    $script:ui.Report.IsEnabled = $true
    if (-not $d.Findings.Count) { Add-Card '#1F8A70' @((New-Text 'No known problem found' -Size 16 -Bold), (New-Text 'None of the checks that ran matched a known problem. That does not prove there is none.' '#B9C4CC')) }
    foreach ($x in $d.Findings) {
        $accent = '#D9A441'; $label = 'WARNING'
        if ($x.Kind -eq 'cause') { $accent = '#E0604F'; $label = 'POSSIBLE CAUSE' } elseif ($x.Kind -eq 'info') { $accent = '#5B9BD5'; $label = 'INFO' }
        $kids = @((New-Text "$label  |  $($x.Confidence)" $accent 12 -Bold), (New-Text $x.Title -Size 17 -Bold), (New-Text $x.Why '#B9C4CC'), (New-Text "Do this: $($x.Advice)"), (New-Text "Evidence: $($x.Evidence -join ';  ')" '#8996A1' 12))
        foreach ($id in $x.Fixes) {
            $btn = New-Object Windows.Controls.Button
            $btn.Content = (Get-FixInfo $id $d.Evidence).Title
            $btn.Tag = $id
            $btn.HorizontalAlignment = 'Left'
            $btn.Margin = '0,4,0,8'
            $btn.Add_Click({ param($s, $e) Invoke-FixFromWindow ([string]$s.Tag) })
            $kids += $btn
        }
        Add-Card $accent $kids
    }
    if ($d.ChangesBefore.Count) {
        $kids = @((New-Text 'What changed before the first recorded crash' -Size 16 -Bold), (New-Text 'Timing is a lead, not proof.' '#98A5B0'))
        foreach ($c in ($d.ChangesBefore | Select-Object -First 8)) { $kids += New-Text ('{0} h before  -  {1}: {2}' -f $c.HoursBefore, $c.Type, $c.What) '#B9C4CC' }
        Add-Card '#8A7BD1' $kids
    }
    $nc = @($d.Evidence.NotChecked | ForEach-Object { $_.Check })
    if ($nc.Count) { Add-Card '#6B7781' @((New-Text 'Could not check' -Bold), (New-Text ($nc -join ', ') '#B9C4CC')) }
}

function Invoke-FixFromWindow([string]$Id) {
    try {
        $info = Get-FixInfo $Id $script:diag.Evidence
        $undo = 'This cannot be undone here.'
        if ($info.Undo) { $undo = 'You can undo this later.' } elseif ($Id -like 'open-*') { $undo = '' }
        if ([Windows.MessageBox]::Show($script:ui.Window, (($info.Preview -join "`n") + "`n`n$undo"), $info.Title, 'OKCancel', 'Question') -ne 'OK') { return }
        Set-Status 'Working...'
        # The installer can take minutes, so it runs outside the window thread.
        if ($Id -eq 'install-vcredist') { Start-Background { param($root, $id, $ev, $j) Invoke-Fix $id $ev $j } @($script:root, $Id, $script:diag.Evidence, $script:journal) { param($r) Set-Status ([string]@($r)[-1]) } }
        else { Set-Status (Invoke-Fix $Id $script:diag.Evidence $script:journal) }
    } catch { Set-Status "Not completed: $($_.Exception.Message)" }
}

# Runs $Body in the background with the engine loaded, then calls $Done (window thread) with its output.
function Start-Background([scriptblock]$Body, [object[]]$Arguments, [scriptblock]$Done) {
    if ($script:job) { Set-Status 'Please wait for the current task to finish.'; return }
    $ps = [powershell]::Create()
    $load = "foreach (`$f in 'Core','Fixes','Gpu','Evidence','Rules','Insight') { . (Join-Path `$args[0] `"src\`$f.ps1`") }; `$b = [scriptblock]::Create(`$args[1]); `$a = `$args[2]; & `$b @a"
    [void]$ps.AddScript($load).AddArgument($script:root).AddArgument($Body.ToString()).AddArgument($Arguments)
    $script:job = @{ PS = $ps; Handle = $ps.BeginInvoke(); Done = $Done }
    $script:ui.Check.IsEnabled = $false
    $script:timer.Start()
}
function Complete-Background {
    if ($script:watch -and $script:watch.Last -and -not $script:watch.Stop) {
        $x = $script:watch.Last
        $temp = 'temperature not available'
        if ($null -ne $x.TempC) { $temp = '{0:n0} C' -f $x.TempC }
        Set-Status ('Watching {0}: {1:n0}% GPU, {2}, {3} GB RAM free, {4} samples' -f $x.Adapter, $x.Util, $temp, $x.FreeRamGB, $script:watch.Count)
    }
    if (-not $script:job -or -not $script:job.Handle.IsCompleted) { return }
    $script:timer.Stop()
    $j = $script:job
    $script:job = $null
    try { $r = $j.PS.EndInvoke($j.Handle); & $j.Done $r }
    catch { $m = $_.Exception; while ($m.InnerException) { $m = $m.InnerException }; Set-Status "Not completed: $($m.Message)" }
    finally {
        $j.PS.Dispose()
        $script:watch = $null
        $script:ui.Watch.Content = 'Watch my session'
        $script:ui.Check.IsEnabled = [bool]$script:path
    }
}

function Show-SessionCards($s) {
    $script:ui.Cards.Children.Clear()
    $script:diag = $null
    $script:ui.Report.IsEnabled = $false
    $kids = @((New-Text 'Session result' -Size 17 -Bold), (New-Text ('{0}: {1} samples, {2} under gaming load' -f $s.Adapter, $s.Samples, $s.LoadedSamples) '#B9C4CC'))
    foreach ($a in $s.Advice) { $kids += New-Text $a }
    $facts = @()
    if ($null -ne $s.MaxTempC) { $facts += 'Hottest: {0:n0} C' -f $s.MaxTempC }
    if ($null -ne $s.MaxVramPercent) { $facts += "Most video memory: $($s.MaxVramPercent)%" }
    if ($null -ne $s.ThermalPercent) { $facts += "Heat limited: $($s.ThermalPercent)% of loaded time" }
    if ($null -ne $s.MinFreeRamGB) { $facts += "Lowest free RAM: $($s.MinFreeRamGB) GB" }
    $kids += New-Text ($facts -join '   |   ') '#B9C4CC' 13
    if ($s.NotMeasured.Count) { $kids += New-Text "Not measured on this card: $($s.NotMeasured -join ', ')" '#D9A441' 13 }
    Add-Card '#1F8A70' $kids
}

function Select-GamePath([string]$Path, [string]$Name) {
    $script:path = $Path
    $script:ui.Heading.Text = $Name
    $script:ui.Check.IsEnabled = (-not $script:job)
}

function Initialize-Window([string]$Root, [string]$Journal) {
    $script:root = $Root; $script:journal = $Journal; $script:job = $null; $script:watch = $null; $script:diag = $null; $script:path = $null
    $w = [Windows.Markup.XamlReader]::Parse($script:WindowXaml)
    $script:ui = @{ Window = $w }
    foreach ($n in 'Browse', 'Undo', 'Games', 'Check', 'Watch', 'Report', 'Heading', 'Status', 'Cards') { $script:ui[$n] = $w.FindName($n) }
    $script:timer = New-Object Windows.Threading.DispatcherTimer
    $script:timer.Interval = [TimeSpan]::FromMilliseconds(300)
    $script:timer.Add_Tick({ Complete-Background })

    $script:ui.Games.Add_SelectionChanged({ $g = $script:ui.Games.SelectedItem; if ($g) { Select-GamePath $g.Path $g.Name } })
    $script:ui.Browse.Add_Click({
            Add-Type -AssemblyName System.Windows.Forms
            $d = New-Object Windows.Forms.FolderBrowserDialog
            $d.Description = 'Choose the game folder'
            if ([string]$d.ShowDialog() -eq 'OK') { $script:ui.Games.SelectedItem = $null; Select-GamePath $d.SelectedPath (Split-Path $d.SelectedPath -Leaf) }
        })
    $script:ui.Check.Add_Click({
            $script:ui.Cards.Children.Clear()
            $script:ui.Report.IsEnabled = $false
            Set-Status 'Checking. Nothing is being changed...'
            Start-Background { param($root, $path) Invoke-Diagnosis $path (Join-Path $root 'rules') 7 } @($script:root, $script:path) { param($r) Show-DiagnosisCards @($r)[-1]; Set-Status 'Check finished. Fixes ask before they change anything.' }
        })
    $script:ui.Watch.Add_Click({
            if ($script:watch) { $script:watch.Stop = $true; Set-Status 'Finishing...'; return }
            if ($script:job) { Set-Status 'Please wait for the current task to finish.'; return }
            $script:watch = [hashtable]::Synchronized(@{ Quiet = $true; Stop = $false })
            $script:ui.Watch.Content = 'Stop and show result'
            Set-Status 'Watching. Start your game now; stops by itself after 4 hours.'
            Start-Background { param($state) Watch-Session 240 5 'Auto' $state } @(, $script:watch) { param($r) Show-SessionCards @($r)[-1]; Set-Status 'Session finished.' }
        })
    $script:ui.Undo.Add_Click({
            if ([Windows.MessageBox]::Show($script:ui.Window, 'Undo the last change made by Game Doctor?', 'Undo', 'OKCancel', 'Question') -ne 'OK') { return }
            try { Set-Status (Undo-LastFix $script:journal) } catch { Set-Status "Not undone: $($_.Exception.Message)" }
        })
    $script:ui.Report.Add_Click({
            $d = New-Object Microsoft.Win32.SaveFileDialog
            $d.Filter = 'JSON report|*.json'
            $d.FileName = 'GameDoctor-report-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss')
            if ($d.ShowDialog($script:ui.Window)) {
                try { Get-RedactedText ($script:diag | ConvertTo-Json -Depth 8) | Set-Content -LiteralPath $d.FileName -Encoding UTF8 -ErrorAction Stop; Set-Status 'Report saved. Read it before sharing.' } catch { Set-Status "Not saved: $($_.Exception.Message)" }
            }
        })
    $w.Add_Closing({ if ($script:watch) { $script:watch.Stop = $true }; $script:timer.Stop() })
    $w
}

function Show-GameDoctorWindow([string]$Root, [string]$Journal) {
    $w = Initialize-Window $Root $Journal
    foreach ($g in @(Get-InstalledGames)) { [void]$script:ui.Games.Items.Add($g) }
    if (-not $script:ui.Games.Items.Count) { Set-Status 'No Steam or Epic games found. Use "Choose another folder".' }
    [void]$w.ShowDialog()
}
