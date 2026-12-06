"""Display installer choices on the terminal's alternate screen."""

import os
import sys
import textwrap

try:
    import curses
except ImportError:
    sys.exit(125)


def clean(text):
    return ''.join(char if char.isprintable() else ' ' for char in text)


def menu(screen, title, choices, details):
    rows, cols = screen.getmaxyx()
    if rows < 16 or cols < 44:
        return 125

    accent = curses.A_BOLD
    if 'NO_COLOR' not in os.environ and curses.has_colors():
        curses.use_default_colors()
        curses.init_pair(1, curses.COLOR_CYAN, -1)
        accent |= curses.color_pair(1)
    try:
        curses.curs_set(0)
    except curses.error:
        pass

    selected = 0
    offset = None
    while True:
        rows, cols = screen.getmaxyx()
        screen.erase()
        if rows < 16 or cols < 44:
            screen.addnstr(0, 0, 'Resize the terminal or press Esc', max(0, cols - 1))
            if screen.getch() == 27:
                return 1
            continue

        width = cols - 6
        question = textwrap.wrap(title, width)[:3]
        body_top = 4
        menu_top = rows - len(choices) - len(question) - 3
        page = menu_top - body_top - 1
        lines = [(part, accent if line and not line.startswith(' ') else curses.A_NORMAL)
                 for line in details for part in (textwrap.wrap(line, width) or [''])]
        last = max(0, len(lines) - page)
        offset = last if offset is None else min(last, offset)

        screen.box()
        screen.addstr(1, 3, 'REVENANT  /  INSTALLER', accent)
        screen.hline(2, 1, curses.ACS_HLINE, cols - 2)
        for row, (line, style) in enumerate(lines[offset:offset + page], body_top):
            screen.addnstr(row, 3, line, width, style)

        for row, line in enumerate(question, menu_top):
            screen.addnstr(row, 3, line, width, curses.A_BOLD)
        for index, label in enumerate(choices):
            marker = '> ' if index == selected else '  '
            style = curses.A_REVERSE | curses.A_BOLD if index == selected else curses.A_NORMAL
            screen.addnstr(menu_top + len(question) + index, 3, marker + label, width, style)

        footer = 'Arrows  Enter  Esc'
        if last:
            footer += f'  PgUp/PgDn  {offset + page}/{len(lines)}'
        screen.addnstr(rows - 2, 3, footer, width, accent)
        key = screen.getch()
        if key in (10, 13, curses.KEY_ENTER):
            return 10 + selected
        if key == 27:
            return 1
        if key in (curses.KEY_UP, curses.KEY_LEFT):
            selected = (selected - 1) % len(choices)
        elif key in (curses.KEY_DOWN, curses.KEY_RIGHT, 9):
            selected = (selected + 1) % len(choices)
        elif key == curses.KEY_PPAGE:
            offset = max(0, offset - page)
        elif key == curses.KEY_NPAGE:
            offset = min(last, offset + page)


if __name__ == '__main__':
    with os.fdopen(3, encoding='utf-8', errors='replace') as context:
        details = [clean(line.rstrip('\n')) for line in context]
    os.environ.setdefault('ESCDELAY', '25')
    try:
        sys.exit(curses.wrapper(menu, clean(sys.argv[1]), list(map(clean, sys.argv[2:])), details))
    except curses.error:
        sys.exit(125)
    except KeyboardInterrupt:
        sys.exit(130)
