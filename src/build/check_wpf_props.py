#!/usr/bin/env python3
"""Static check of WPF property assignments in Glyphix.ps1 against MainWindow.xaml.

Why: PowerShell only fails at run time with "The property 'Background' cannot be found on this object", and only on the
code path that touches it. This script finds such assignments without Windows.

What it checks (every `$<expr>.<Prop> = ...` and `$<expr>.Set<Prop>(...)` in Glyphix.ps1):
  1. `$script:ui.<Name>.<Prop> =`   - <Name> is an x:Name from MainWindow.xaml; its element type must have <Prop> (whitelist table below).
  2. `$<var>.<Prop> =`               - <var> was created in the same function by `New-Object System.Windows.<...>.<Type>` or `[...Type]::new()`.
  3. `$script:Window.<Prop> =`       - the Window type.
  4. A typed parameter ([string]/[int]/[bool]/[double]/...) that is reassigned (PowerShell variables are case-insensitive: `[string]$Pill`
     and `$pill = New-Object Border` are ONE variable, and the Border is silently converted to a string) or used as `$param.Prop =`.
Usage: check_wpf_props.py [Glyphix.ps1 [MainWindow.xaml]]    exit code 1 if anything is found.
"""
import os
import re
import sys
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
XNS = '{http://schemas.microsoft.com/winfx/2006/xaml}'

# ---------- whitelist: settable properties per WPF type (own + inherited, see BASES) ----------
P = lambda s: set(s.split())
OWN = {
    'DependencyObject': P(''),
    'UIElement': P('Visibility IsEnabled Opacity OpacityMask Effect RenderTransform RenderTransformOrigin SnapsToDevicePixels ClipToBounds Clip '
                   'IsHitTestVisible Focusable AllowDrop IsManipulationEnabled CacheMode BitmapEffect BitmapEffectInput Uid'),
    'FrameworkElement': P('Name Tag Width Height MinWidth MaxWidth MinHeight MaxHeight Margin HorizontalAlignment VerticalAlignment Style ToolTip Cursor '
                          'DataContext FlowDirection LayoutTransform ContextMenu FocusVisualStyle UseLayoutRounding OverridesDefaultStyle '
                          'Language InputScope ForceCursor Resources'),
    'Control': P('Background Foreground BorderBrush BorderThickness FontFamily FontSize FontStretch FontStyle FontWeight HorizontalContentAlignment '
                 'VerticalContentAlignment Padding Template TabIndex IsTabStop'),
    'ContentControl': P('Content ContentTemplate ContentTemplateSelector ContentStringFormat'),
    'HeaderedContentControl': P('Header HeaderTemplate HeaderTemplateSelector HeaderStringFormat'),
    'Panel': P('Background IsItemsHost'),
    'Decorator': P('Child'),
    'Border': P('Background BorderBrush BorderThickness CornerRadius Padding'),
    'StackPanel': P('Orientation'),
    'WrapPanel': P('Orientation ItemWidth ItemHeight'),
    'UniformGrid': P('Rows Columns FirstColumn'),
    'Grid': P('ShowGridLines'),
    'TextBlock': P('Text Foreground Background FontFamily FontSize FontStretch FontStyle FontWeight TextWrapping TextTrimming TextAlignment '
                   'TextDecorations Padding LineHeight LineStackingStrategy BaselineOffset IsHyphenationEnabled TextEffects'),
    'TextBoxBase': P('IsReadOnly AcceptsReturn AcceptsTab VerticalScrollBarVisibility HorizontalScrollBarVisibility CaretBrush SelectionBrush '
                     'SelectionOpacity UndoLimit IsUndoEnabled AutoWordSelection IsReadOnlyCaretVisible'),
    'TextBox': P('Text TextWrapping TextAlignment MaxLength MaxLines MinLines SelectionStart SelectionLength SelectedText CaretIndex CharacterCasing TextDecorations'),
    'ButtonBase': P('Command CommandParameter CommandTarget ClickMode'),
    'Button': P('IsDefault IsCancel'),
    'ToggleButton': P('IsChecked IsThreeState'),
    'Image': P('Source Stretch StretchDirection'),
    'ItemsControl': P('ItemsSource ItemTemplate ItemTemplateSelector ItemsPanel ItemContainerStyle DisplayMemberPath ItemStringFormat AlternationCount'),
    'Selector': P('SelectedIndex SelectedItem SelectedValue SelectedValuePath IsSynchronizedWithCurrentItem IsTextSearchEnabled'),
    'ListBox': P('SelectionMode'),
    'ScrollViewer': P('HorizontalScrollBarVisibility VerticalScrollBarVisibility CanContentScroll PanningMode'),
    'RangeBase': P('Value Minimum Maximum SmallChange LargeChange'),
    'ProgressBar': P('IsIndeterminate Orientation'),
    'Run': P('Text Foreground Background FontFamily FontSize FontStretch FontStyle FontWeight TextDecorations Name Tag ToolTip Cursor Style Language '
             'FlowDirection DataContext'),
    'Hyperlink': P('NavigateUri TargetName Command CommandParameter CommandTarget Foreground Background FontFamily FontSize FontStretch FontStyle '
                   'FontWeight TextDecorations Name Tag ToolTip Cursor Style IsEnabled Language FlowDirection DataContext Focusable'),
    'ColumnDefinition': P('Width MinWidth MaxWidth SharedSizeGroup'),
    'RowDefinition': P('Height MinHeight MaxHeight SharedSizeGroup'),
    'Window': P('Title Icon WindowStyle WindowState ResizeMode Topmost ShowInTaskbar WindowStartupLocation Left Top Owner AllowsTransparency SizeToContent '
                'ShowActivated DialogResult TaskbarItemInfo'),
    'ComboBox': P('IsEditable IsDropDownOpen Text StaysOpenOnEdit MaxDropDownHeight IsReadOnly'),
    'Expander': P('IsExpanded ExpandDirection'),
    'Popup': P('IsOpen Placement PlacementTarget PlacementRectangle StaysOpen AllowsTransparency Child HorizontalOffset VerticalOffset PopupAnimation'),
    'ContextMenu': P('IsOpen Placement PlacementTarget PlacementRectangle StaysOpen HorizontalOffset VerticalOffset HasDropShadow'),
    'MenuItem': P('Icon IsChecked IsCheckable InputGestureText Command CommandParameter CommandTarget StaysOpenOnClick'),
}
BASES = {
    'UIElement': ['DependencyObject'], 'FrameworkElement': ['UIElement'], 'Control': ['FrameworkElement'], 'ContentControl': ['Control'],
    'HeaderedContentControl': ['ContentControl'], 'Panel': ['FrameworkElement'], 'Decorator': ['FrameworkElement'], 'Border': ['Decorator'],
    'StackPanel': ['Panel'], 'WrapPanel': ['Panel'], 'UniformGrid': ['Panel'], 'Grid': ['Panel'], 'TextBlock': ['FrameworkElement'],
    'TextBoxBase': ['Control'], 'TextBox': ['TextBoxBase'], 'ButtonBase': ['ContentControl'], 'Button': ['ButtonBase'], 'ToggleButton': ['ButtonBase'],
    'CheckBox': ['ToggleButton'], 'RadioButton': ['ToggleButton'], 'Image': ['FrameworkElement'], 'ItemsControl': ['Control'], 'Selector': ['ItemsControl'], 'ListBox': ['Selector'],
    'ScrollViewer': ['ContentControl'], 'RangeBase': ['Control'], 'ProgressBar': ['RangeBase'], 'Window': ['ContentControl'],
    'ComboBox': ['Selector'], 'Expander': ['HeaderedContentControl'], 'Popup': ['FrameworkElement'], 'ContextMenu': ['ItemsControl'],
    'MenuItem': ['HeaderedContentControl', 'ItemsControl'], 'ColumnDefinition': [], 'RowDefinition': [], 'Run': [], 'Hyperlink': [],
}
# events (Add_<Name> / add_<Name>): a misspelt or non-existent event is a run-time error that only shows on the code path that subscribes
EV = {
    'UIElement': P('MouseLeftButtonUp MouseLeftButtonDown MouseRightButtonUp MouseRightButtonDown MouseUp MouseDown MouseMove MouseEnter MouseLeave MouseWheel '
                   'PreviewMouseWheel PreviewMouseLeftButtonDown PreviewMouseLeftButtonUp PreviewMouseDown PreviewMouseUp PreviewKeyDown PreviewKeyUp KeyDown KeyUp '
                   'GotFocus LostFocus GotKeyboardFocus LostKeyboardFocus IsEnabledChanged IsVisibleChanged DragEnter DragOver Drop PreviewTextInput TextInput'),
    'FrameworkElement': P('Loaded Unloaded SizeChanged ContextMenuOpening ToolTipOpening ToolTipClosing DataContextChanged Initialized'),
    'ButtonBase': P('Click'), 'ToggleButton': P('Checked Unchecked Indeterminate'), 'TextBoxBase': P('TextChanged SelectionChanged'), 'Selector': P('SelectionChanged'),
    'ScrollViewer': P('ScrollChanged'), 'RangeBase': P('ValueChanged'), 'Popup': P('Opened Closed'), 'Expander': P('Expanded Collapsed'), 'ComboBox': P('DropDownOpened DropDownClosed'),
    'Hyperlink': P('Click RequestNavigate MouseLeftButtonUp MouseLeftButtonDown MouseEnter MouseLeave'),
    'Window': P('Closing Closed SourceInitialized ContentRendered Activated Deactivated StateChanged LocationChanged'), 'Image': P('ImageFailed'),
}
KNOWN_TYPES = set(BASES) | set(OWN)
# read-only / not assignable even though the name exists
READONLY = P('Children ColumnDefinitions RowDefinitions Items Inlines ActualWidth ActualHeight Parent IsLoaded IsVisible IsFocused IsMouseOver '
             'HasItems IsPressed RenderSize DesiredSize Triggers')


def props_of(tname, seen=None):
    out = set(OWN.get(tname, ()))
    for b in BASES.get(tname, ()):
        out |= props_of(b)
    return out


def events_of(tname):
    out = set(EV.get(tname, ()))
    for b in BASES.get(tname, ()):
        out |= events_of(b)
    return out


def load_xaml(path):
    names = {}
    root = ET.parse(path).getroot()
    for el in root.iter():
        n = el.attrib.get(XNS + 'Name') or el.attrib.get('Name')
        if n:
            names[n] = el.tag.split('}')[-1]
    return names


def strip_comment(line):
    """cut a trailing # comment (not inside quotes)"""
    q = None
    for i, ch in enumerate(line):
        if q:
            if ch == q:
                q = None
        elif ch in '\'"':
            q = ch
        elif ch == '#' and (i == 0 or line[i - 1] in ' \t;'):
            return line[:i]
    return line


NEW_OBJ = re.compile(r'^\s*\$(\w+)\s*=\s*(?:\(\s*)?(?:New-Object\s+(?:-TypeName\s+)?\(?\s*[\'"]?(?:System\.Windows\.[\w.]*?\.)?(\w+)[\'"]?|\[System\.Windows\.[\w.]*?\.(\w+)\]::new\()', re.I)
ANY_ASSIGN = re.compile(r'^\s*\$(\w+)\s*=', re.I)
UI_ASSIGN = re.compile(r'\$script:ui\.(\w+)\.(\w+)\s*=(?!=)', re.I)
WIN_ASSIGN = re.compile(r'\$script:Window\.(\w+)\s*=(?!=)', re.I)
VAR_ASSIGN = re.compile(r'(?<![\w:.])\$(\w+)\.(\w+)\s*=(?!=)')
VAR_SET = re.compile(r'(?<![\w:.])\$(\w+)\.(Set\w+)\(')
UI_SET = re.compile(r'\$script:ui\.(\w+)\.(Set\w+)\(', re.I)
UI_EVENT = re.compile(r'\$script:ui\.(\w+)\.[Aa]dd_(\w+)\(')
WIN_EVENT = re.compile(r'\$script:Window\.[Aa]dd_(\w+)\(')
VAR_EVENT = re.compile(r'(?<![\w:.])\$(\w+)\.[Aa]dd_(\w+)\(')
FUNC = re.compile(r'^\s*function\s+([\w-]+)', re.I)
PARAM_TYPED = re.compile(r'\[(string|int|long|double|bool|switch|datetime|guid)\]\s*\$(\w+)', re.I)


def param_types(lines, start):
    """typed parameters of the function that begins at lines[start]: text of the balanced param( ... ) block"""
    text = '\n'.join(strip_comment(l) for l in lines[start:start + 40])
    m = re.search(r'param\s*\(', text, re.I)
    if not m or text[:m.start()].count('{') > 1:
        return {}
    depth, j = 1, m.end()
    while j < len(text) and depth:
        depth += {'(': 1, ')': -1}.get(text[j], 0)
        j += 1
    return {tm.group(2).lower(): tm.group(1).lower() for tm in PARAM_TYPED.finditer(text[m.end():j])}


def main():
    ps1 = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, 'Glyphix.ps1')
    xaml = sys.argv[2] if len(sys.argv) > 2 else os.path.join(HERE, 'MainWindow.xaml')
    names = load_xaml(xaml)
    lines = open(ps1, encoding='utf-8-sig').read().replace('\r\n', '\n').split('\n')
    findings = []

    def check(ln, owner, ttype, prop, what):
        if ttype not in KNOWN_TYPES:
            return
        if prop in READONLY and prop not in OWN.get(ttype, ()):
            findings.append((ln, 'read-only property %s on %s (%s)' % (prop, ttype, what)))
        elif prop not in props_of(ttype):
            findings.append((ln, "property '%s' does not exist on %s (%s)" % (prop, ttype, what)))

    # function scopes: variable (lower-case) -> WPF type, typed params
    scope = {}
    typed = {}
    here_end = None
    for i, raw in enumerate(lines, 1):
        if here_end:                         # inside a here-string (embedded scripts): not this file's own code
            if raw.startswith(here_end):
                here_end = None
            continue
        m = re.search(r"@(['\"])\s*$", raw)
        if m:
            here_end = m.group(1) + '@'
            continue
        line = strip_comment(raw)
        fm = FUNC.match(line)
        if fm:
            scope, typed = {}, {}
            typed.update(param_types(lines, i - 1))

        # 4. typed parameter reassigned / used as an object
        am = ANY_ASSIGN.match(line)
        if am and am.group(1).lower() in typed and not fm:
            v = am.group(1)
            if NEW_OBJ.match(line) or re.match(r'^\s*\$%s\s*=\s*\[(?!%s)' % (v, typed[v.lower()]), line, re.I) and '::new' in line:
                findings.append((i, "$%s is a typed parameter [%s]: assigning a new object converts it (PowerShell variables are case-insensitive) - rename the local or the parameter"
                                 % (v, typed[v.lower()])))
        for vm in VAR_ASSIGN.finditer(line):
            v, prop = vm.group(1), vm.group(2)
            if v.lower() in typed and not NEW_OBJ.match(line) and typed[v.lower()] in ('string', 'int', 'long', 'double', 'bool', 'switch'):
                findings.append((i, "$%s.%s = ... but $%s is a [%s] parameter (a %s has no settable properties)" % (v, prop, v, typed[v.lower()], typed[v.lower()])))

        # 2. locals created with New-Object
        nm = NEW_OBJ.match(line)
        if nm:
            scope[nm.group(1).lower()] = nm.group(2) or nm.group(3)
        elif am and not fm:
            scope.pop(am.group(1).lower(), None)       # reassigned to something else: type unknown from here on

        # 1. $script:ui.<Name>.<Prop> =
        for um in UI_ASSIGN.finditer(line):
            n, prop = um.group(1), um.group(2)
            if n not in names:
                findings.append((i, "$script:ui.%s: no element with x:Name='%s' in the XAML" % (n, n)))
                continue
            check(i, n, names[n], prop, '$script:ui.%s is <%s>' % (n, names[n]))
        for um in UI_SET.finditer(line):
            n, meth = um.group(1), um.group(2)
            if n in names and meth != 'SetValue' and meth[3:] not in props_of(names[n]) and names[n] in KNOWN_TYPES:
                findings.append((i, "method %s does not exist on %s ($script:ui.%s)" % (meth, names[n], n)))
        # events on named elements / the window / locals created with New-Object
        for em in UI_EVENT.finditer(line):
            n, ev = em.group(1), em.group(2)
            if n in names and names[n] in KNOWN_TYPES and ev not in events_of(names[n]):
                findings.append((i, "event '%s' does not exist on %s ($script:ui.%s)" % (ev, names[n], n)))
        for em in WIN_EVENT.finditer(line):
            if em.group(1) not in events_of('Window'):
                findings.append((i, "event '%s' does not exist on Window" % em.group(1)))
        for em in VAR_EVENT.finditer(line):
            v, ev = em.group(1).lower(), em.group(2)
            if v in scope and scope[v] in KNOWN_TYPES and ev not in events_of(scope[v]):
                findings.append((i, "event '%s' does not exist on %s ($%s)" % (ev, scope[v], em.group(1))))
        # 3. window
        for wm in WIN_ASSIGN.finditer(line):
            check(i, 'Window', 'Window', wm.group(1), '$script:Window is <Window>')
        # 2. local variables
        for vm in VAR_ASSIGN.finditer(line):
            v, prop = vm.group(1).lower(), vm.group(2)
            if v in scope and v not in ('script',):
                check(i, v, scope[v], prop, '$%s is <%s>' % (vm.group(1), scope[v]))
        for vm in VAR_SET.finditer(line):
            v, meth = vm.group(1).lower(), vm.group(2)
            if v in scope and scope[v] in KNOWN_TYPES and meth != 'SetValue' and meth[3:] not in props_of(scope[v]):
                findings.append((i, "method %s does not exist on %s ($%s)" % (meth, scope[v], vm.group(1))))

    for ln, msg in findings:
        print('%s:%d: %s' % (os.path.basename(ps1), ln, msg))
    print('check_wpf_props: %d element(s) in XAML, %d finding(s)' % (len(names), len(findings)))
    sys.exit(1 if findings else 0)


if __name__ == '__main__':
    main()
