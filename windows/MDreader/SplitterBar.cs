using Microsoft.UI.Xaml.Controls;

namespace MDreader;

/// <summary>
/// The sidebar/column separator: sets the resize cursor. Hosted in MainWindow.xaml with the
/// divider line as its Content. A <see cref="UserControl"/> because WinUI controls are sealed
/// and <c>UIElement.ProtectedCursor</c> is only reachable from a derived class.
/// </summary>
public sealed class SplitterBar : UserControl
{
    public SplitterBar()
    {
        ProtectedCursor = Microsoft.UI.Input.InputSystemCursor.Create(
            Microsoft.UI.Input.InputSystemCursorShape.SizeWestEast);
    }
}
