# Curva — передача к Stage 09 · Raster Engine

Владелец принял **Stage 08 · Text Engine** на **Build 63** 3 декабря 2026 года. В Swift Playgrounds на iPadOS 27.2.1 зафиксировано **44 PASS**, Compiler ≥ 6.2 · Swift language 5.x. [Отчёт Build 63](TEST_REPORT_STAGE_08_BUILD_63.txt)

## С чего начать

- База Stage 09 — принятый Build 63 из ветки `docs/stage-08-handoff`. Пакет приложения находится в `Curva.swiftpm`. Для продолжения в новом чате достаточно ссылки на этот Handoff. [Ветка передачи](https://github.com/djPtrvch/Curva-App/tree/docs/stage-08-handoff) · [Скачать CURVA_STAGE_08_BUILD_63_HANDOFF.zip](https://raw.githubusercontent.com/djPtrvch/Curva-App/docs/stage-08-handoff/CURVA_STAGE_08_BUILD_63_HANDOFF.zip)
- Сверьте [AGENTS.md](AGENTS.md), [PROJECT_STATUS.md](PROJECT_STATUS.md), [UI_GUIDELINES.md](UI_GUIDELINES.md), [ROADMAP.md](ROADMAP.md) и §§ 14–15, 24–25, 28, 30 и 37 [SPECIFICATION.md](SPECIFICATION.md). Техническая схема растра и хранения описана в [GRAPHIC_APP_PLAN.md](GRAPHIC_APP_PLAN.md).
- Следующая выдача с изменениями приложения будет **Stage 09 · Build 64**. Для запуска и приёмки используйте Swift Playgrounds на iPad. [Проверки Build 63](README.md#что-проверить-на-ipad)

## Принятая основа

- В Inspector редактируются шрифты, начертание, интервалы, выравнивание, заливка, градиент и обводка текста. Рамка обычного текста подгоняется двойным тапом и растёт при переполнении после увеличения Size.
- **Text on Path** и **Text in Shape** создают отдельный редактируемый слой с копией исходной геометрии. **Reverse Path Direction** меняет направление открытой кривой. **Convert Text to Path** сохраняет отверстия букв и оформление, а цветные эмодзи остаются редактируемым текстом.
- **Layers** поддерживает перестановку и вложение с анимацией. **Inside** и **Outside** выбирают отдельные кромки слоя Stroke Outline. В **Select** точное касание фигуры имеет приоритет перед соседней зоной захвата.
- Схема документа **v21** читает v1–v20. Холст, миниатюры и растровый экспорт используют `SceneRenderer`. В отчёте Build 63 уже есть **JPEG EXIF orientation**, **Raster round-trip** и **Cover composition**.
- Доступ к установленным пользователем шрифтам зависит от возможности Fonts → Use Installed Fonts в подписи приложения. Для текущего App Playground доступ пока не подтверждён. SF Symbols используются в интерфейсе. Вставка символов в экспортируемые работы требует проверки условий использования. [Статус проекта](PROJECT_STATUS.md)

## Работа этапа 09

1. Сверить импорт PNG/JPEG из Files и Photos, ориентацию EXIF, альфу, Crop, поворот и отражение. Точки входа — `RasterIO.swift`, `RasterReference.swift`, `RasterCropFields.swift`, `SceneRenderer.swift` и `RasterExport.swift`.
2. Добавить базовые Image Adjustments по § 14 с предпросмотром, сбросом и обходом коррекции. Сохранять параметры отдельно от исходного файла и использовать ту же последовательность коррекций для холста и экспорта из оригинала.
3. Проверить Undo/Redo, сохранение и повторное открытие, PNG с альфой, JPEG с фоном и неизменность байтов оригинала. Curves, Levels и HSL запланированы на Stage 10. [Дорожная карта](ROADMAP.md)
