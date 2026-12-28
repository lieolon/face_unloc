# Changelog / Изменения

## 0.3.1 — 2026-12-28

- Slightly faster unlock: recognition models are warmed up while the camera is starting.
  Чуть более быстрый вход: модели распознавания прогреваются, пока включается камера.
- The local event log now records how long each unlock stage takes (`unlock-timing`), without images or face vectors.
  В локальный журнал пишется длительность этапов разблокировки (`unlock-timing`), без снимков и векторов лица.
- Homebrew: `brew install --cask lieolon/tap/faceunlock` ([lieolon/homebrew-tap](https://github.com/lieolon/homebrew-tap)).
  Установка через Homebrew из своего каталога.

## 0.3.0 — 2026-12-06

- English interface. The language follows the system and can be switched on the Settings tab.
  Английский интерфейс: язык берётся из системы, его можно сменить на вкладке «Настройки».
- Bilingual DMG installer background and camera permission prompt.
  Фон установщика и системный запрос доступа к камере на двух языках.
- English README and installation guide. Английские README и инструкция по установке.

## 0.2.0 — 6 декабря 2026

- Своя иконка приложения и значок в строке меню (перечёркнут, когда разблокировка выключена).
- Окно «О программе».
- В окне настройки — шапка с прогрессом «осталось шагов X из 6».
- Понятное название модели: «ArcFace R50 (InsightFace) · встроенная».
- Установщик DMG с фоном, стрелкой «в Программы» и подсказкой про первый запуск.

## 0.1.1

- «Универсальный доступ»: статус обновляется сам, добавлена кнопка «Перезапустить FaceUnlock».

## 0.1.0

- Первая версия: распознавание ArcFace через CoreML, кворум K из N кадров, проверка живости,
  безопасный ввод пароля только в поле `loginwindow`, шифрованные шаблоны, DMG с вложенной моделью.
