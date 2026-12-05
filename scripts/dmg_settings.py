# Настройки dmgbuild для красивого DMG: фон со стрелкой, иконка тома, раскладка иконок.
# Вызывается из scripts/build_app.sh:  dmgbuild -s scripts/dmg_settings.py -D app=... -D bg=... -D icon=... "FaceUnlock X" out.dmg
import os

app = defines["app"]  # noqa: F821  (dmgbuild подставляет defines)
format = "UDZO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = defines.get("icon")  # noqa: F821
background = defines.get("bg")  # noqa: F821

show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
# Высота с запасом: у кого-то в Finder включены строка вкладок и строка состояния.
window_rect = ((200, 120), (640, 460))
default_view = "icon-view"
show_icon_preview = False
arrange_by = None
icon_size = 112
text_size = 13
label_pos = "bottom"
icon_locations = {
    os.path.basename(app): (160, 165),
    "Applications": (480, 165),
}
