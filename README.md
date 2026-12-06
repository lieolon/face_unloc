<p align="center"><img src="docs/icon.png" width="160" alt="FaceUnlock"></p>

<h1 align="center">FaceUnlock</h1>

<p align="center">
  Разблокировка Mac лицом через встроенную камеру — как Face ID на iPhone.<br>
  Всё локально: снимки лица не сохраняются, в сеть ничего не уходит.
</p>

<p align="center">
  <a href="https://github.com/lieolon/face_unloc/releases/latest"><img alt="Release" src="https://img.shields.io/github/v/release/lieolon/face_unloc?label=%D1%81%D0%BA%D0%B0%D1%87%D0%B0%D1%82%D1%8C&color=4B5BE8"></a>
  <img alt="macOS 15+" src="https://img.shields.io/badge/macOS-15%2B-111?logo=apple">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <a href="https://github.com/lieolon/face_unloc/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/lieolon/face_unloc/actions/workflows/ci.yml/badge.svg"></a>
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-10C2C8"></a>
</p>

<p align="center"><i>English: Face ID-style unlock for Macs with a built-in camera. On-device ArcFace + Vision, liveness checks, password typed only into the Apple-signed login window.</i></p>

> ⚠️ Это удобство, а не защита уровня Touch ID. Обычная 2D-камера не видит глубину, поэтому
> качественная видеозапись лица или маска теоретически могут обмануть проверку. Для FileVault и
> первого входа после перезагрузки пароль всё равно нужен.

## Быстрый старт

1. Скачайте `FaceUnlock-<версия>.dmg` со страницы [Releases](https://github.com/lieolon/face_unloc/releases/latest)
   и перетащите приложение в «Программы».
2. Приложение не нотаризовано Apple, поэтому при первом запуске откройте «Системные настройки →
   Конфиденциальность и безопасность» и нажмите «Всё равно открыть».
3. Пройдите шаги на вкладке «Готовность», добавьте лицо и проверьте его на вкладке «Тест».

Подробно — в [docs/INSTALL.md](docs/INSTALL.md). Нужен Mac на Apple Silicon с macOS 15 или новее и
камерой (у Mac mini и Mac Studio — см. раздел [Камера](#камера)).

## Как это работает

1. Когда экран блокируется, агент в строке меню включает встроенную камеру. USB-камеры, Continuity
   Camera и виртуальные камеры по умолчанию отклоняются.
2. Vision находит лицо и 5 опорных точек. Лицо выравнивается преобразованием подобия по эталону
   ArcFace и вырезается в квадрат 112×112.
3. CoreML-модель превращает лицо в вектор признаков. Этот вектор сравнивается косинусным сходством с
   зарегистрированными шаблонами.
4. Решение принимается не по одному кадру: нужно, чтобы **K из N кадров** совпали с одним и тем же
   человеком, без неоднозначности между людьми, и чтобы проверка живости прошла. Проверка живости
   включает поиск стоп-кадра, микродвижения лица, моргание (по желанию) и PAD-модель (по желанию).
5. Перед вводом пароля агент проверяет:
   - что элемент в фокусе — защищённое поле процесса `loginwindow`, подписанного Apple (проверка
     через `SecCodeCheckValidity`);
   - что поле пустое;
   - что модификаторы не зажаты и пользователь ничего не набирает.

   Только после этого пароль читается из Keychain и вводится посимвольно Unicode-событиями, затем
   нажимается Return.
6. После ручной блокировки, когда вы ещё сидите перед Mac, разблокировка начнётся только если вы
   отойдёте (лица нет 1,5 с) и вернётесь или нажмёте любую клавишу. Выход из сна или заставки
   разблокирует сразу.
7. После 5 неудачных попыток (число настраивается) разблокировка лицом отключается до ручного входа.
   Можно также требовать пароль раз в N часов.

## Сборка из исходников

### 1. Сборка

```bash
scripts/build_app.sh --install
```

Скрипт подписывает приложение первой найденной identity «Apple Development». Нужна именно
**постоянная** подпись: элементы Keychain и системные разрешения привязаны к подписи приложения.
При ad-hoc подписи после каждой пересборки macOS будет заново спрашивать доступ, а на экране
блокировки этот вопрос не увидеть.

### 2. Модель распознавания (обязательно)

Веса модели не входят в репозиторий из-за лицензий. Пример с ArcFace R50 из InsightFace (лицензия
весов разрешает только некоммерческое использование):

```bash
python3.12 -m venv .venv && source .venv/bin/activate
```

```bash
pip install "torch==2.7.0" onnx onnx2torch coremltools numpy pillow
```

```bash
curl -L -o /tmp/buffalo_l.zip https://github.com/deepinsight/insightface/releases/download/v0.7/buffalo_l.zip
```

```bash
unzip -o /tmp/buffalo_l.zip w600k_r50.onnx -d /tmp/buffalo_l
```

```bash
python3 Tools/convert_model.py --onnx /tmp/buffalo_l/w600k_r50.onnx
```

Модель сохраняется в `~/Library/Application Support/FaceUnlock/Models/FaceEmbedder.mlpackage`.
Подходит любая CoreML-модель с таким именем, у которой вход — выровненное лицо 112×112, а выход —
вектор признаков.

Модель для защиты от подделки (PAD) подключать не обязательно. Если она есть, её нужно положить
рядом под именем `AntiSpoof.mlpackage`. Порог и индекс класса «живое лицо» задаются в настройках.

### 3. Настройка в окне «FaceUnlock → Настройка…»

1. Вкладка **Готовность**: дайте доступ к камере и «Универсальному доступу», сохраните пароль входа
   (перед сохранением он проверяется через OpenDirectory) и включите автозапуск.
2. Вкладка **Лица**: «Добавить лицо», затем медленно поверните голову прямо, влево, вправо, вверх и
   вниз. Второе лицо (например, в очках) можно добавить отдельно.
3. Вкладка **Тест**: здесь видно сходство с каждым лицом, состояние глаз, движение и итоговое решение.
   По этим данным подберите **порог сходства** во вкладке «Настройки». Порог должен быть заметно
   выше, чем показывают чужие лица, и ниже, чем показывает ваше.
4. Заблокируйте Mac (Ctrl+Cmd+Q), отойдите и вернитесь, либо закройте крышку и откройте её снова.

### 4. Установщик DMG

```bash
scripts/build_app.sh --universal --with-model --dmg
```

Собирает `build/FaceUnlock-<версия>.dmg` с вложенной моделью (берётся из `~/Library/Application Support/FaceUnlock/Models/`,
см. шаг 2). Для DMG с фоном и раскладкой иконок нужен `dmgbuild` (`pip install dmgbuild`), без
него соберётся простой DMG. Иконку и фон перерисовывает `swift scripts/make_art.swift`.

## Проверка модели (ArcFace R50, 05.12.2026)

Конвертация: CoreML (FP16) против PyTorch — cos 0,997. Эмбеддинг из Swift-кода совпадает с эталоном
PyTorch на той же картинке, то есть порядок каналов и нормировка верные.

Распознавание на публичных фото из примеров `ageitgey/face_recognition` (`FaceUnlock --compare`):

| Пара | Сходство |
|---|---|
| Obama ↔ Obama, три разных снимка | 0,738 / 0,756 / 0,757 |
| Obama ↔ Biden | −0,062 / −0,044 / −0,044 |

Порог по умолчанию 0,52 стоит с запасом с обеих сторон. На живой камере свой порог лучше уточнить во
вкладке «Тест».

Диагностика:

```bash
/Applications/FaceUnlock.app/Contents/MacOS/FaceUnlock --compare a.jpg b.jpg
```

Эта команда находит и выравнивает лица на фото и печатает попарное сходство.

```bash
open -n /Applications/FaceUnlock.app --args --camera-check /tmp/fu-check
```

Эта команда ≈12 с регистрирует лицо во временный шаблон, ≈12 с распознаёт и пишет отчёт в
`/tmp/fu-check/report.txt`.

## Камера

1. Сначала используется встроенная камера Mac.
2. Если её нет, используется камера Apple Studio Display.
3. Если нет и её, нужно включить **«Разрешить внешние камеры»**. Тогда подойдут USB-вебкамера или
   iPhone через Continuity Camera.

У **Mac mini и Mac Studio** встроенной камеры нет, поэтому им нужен третий вариант. Учтите, что
виртуальные камеры (OBS и т.п.) тоже выглядят как «внешние», поэтому этот режим менее безопасен.

## CLI

```bash
/Applications/FaceUnlock.app/Contents/MacOS/FaceUnlock --status
```

Другие флаги: `--reset-lockout`, `--forget-password`, `--forget-faces`, `--compare`, `--embed`, `--camera-check`, `--snapshot`, `--help`.

## Данные

`~/Library/Application Support/FaceUnlock/` (каталог с правами 0700, файлы 0600):

| Файл | Содержимое |
|---|---|
| `settings.json` | Настройки |
| `state.json` | Счётчик ошибок, блокировка, время последнего ручного входа |
| `templates.enc` | Векторы лиц, зашифрованные AES-256-GCM. Ключ хранится в Keychain |
| `events.jsonl` | Журнал событий без паролей, изображений и векторов |
| `Models/` | CoreML-модели |

В Keychain хранятся сервис `com.lielon.FaceUnlock`, учётные записи `login-password` и `template-key`
с атрибутами `ThisDeviceOnly` и без синхронизации с iCloud. Снимки лица никогда не пишутся на диск,
а в сеть приложение не обращается вообще.

## Разработка

```bash
swift test
```

Тесты покрывают ядро (`Sources/FaceUnlockCore`): выравнивание лица, косинусное сходство,
моргание и стоп-кадры, кворум и неоднозначность, политику блокировки, шифрование шаблонов.

```
Sources/FaceUnlockCore/   логика без системных фреймворков (тестируется)
  FaceMath.swift          преобразование подобия по эталону ArcFace, векторная математика
  Liveness.swift          открытость глаз и моргание, микродвижения и стоп-кадр
  AuthEngine.swift        решение по кадрам: кворум K из N, неоднозначность, живость, PAD
  Policy.swift            шлюз после блокировки (A, B, C), блокировка после ошибок, повторный пароль
  Templates.swift         шаблоны, AES-GCM, отбор кадров при регистрации
Sources/FaceUnlock/       приложение
  SessionMonitor.swift    блокировка, заставка, сон дисплея
  CameraFeed.swift        AVCapture, выбор камеры (встроенная по умолчанию)
  FaceAnalyzer.swift      Vision, 5 точек, выравнивание 112×112
  Embedder.swift          CoreML: автоопределение входа, эмбеддер и PAD
  UnlockAgent.swift       оркестрация на экране блокировки
  PasswordInjector.swift  проверки AX и подписи loginwindow, ввод Unicode-событиями
  SecretStore.swift       Keychain
  Models.swift, Views.swift, main.swift   интерфейс (строка меню и SwiftUI) и CLI
```

## Ограничения

- После перезагрузки или выхода из системы агент не запущен, поэтому первый вход всегда по паролю.
- Поверх экрана блокировки нет анимаций: для этого нужен приватный SkyLight API. При неудачной
  попытке проигрывается системный звук.
- Если сменили пароль macOS, обновите его во вкладке «Готовность». Иначе агент будет вводить старый
  пароль, и каждая такая попытка засчитается системой как ошибка входа.

## Лицензия

Код — [MIT](LICENSE). Модель распознавания ArcFace R50 ([InsightFace](https://github.com/deepinsight/insightface)),
вложенная в готовые сборки, под эту лицензию не подпадает: её веса разрешено использовать только
некоммерчески. Если вы собираете коммерческий продукт, замените модель своей.

Безопасность: см. [SECURITY.md](SECURITY.md). История версий: [CHANGELOG.md](CHANGELOG.md).
