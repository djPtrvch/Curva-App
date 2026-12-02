# Curva — передача к Stage 08 · Text Engine

Владелец принял **Stage 07 · Vector Geometry** на **Build 48** в Swift Playgrounds на iPad. Диагностика зафиксировала **36 PASS** на iPadOS 27.2.1, Compiler ≥ 6.2 · Swift language 5.x. Владелец подтвердил, что мерцание рамки Warp устранено. [Отчёт Build 48](TEST_REPORT_STAGE_07_BUILD_48.txt)

## С чего начать

- База Stage 08 — принятый Build 48 из ветки `docs/stage-07-handoff`. Для нового чата достаточно ссылки на этот Handoff. Исходники находятся в `Curva.swiftpm`. [Ветка передачи](https://github.com/djPtrvch/Curva-App/tree/docs/stage-07-handoff) · [Архив Build 48](CURVA_STAGE_07_BUILD_48_HANDOFF.zip)
- Откройте [AGENTS.md](AGENTS.md), [PROJECT_STATUS.md](PROJECT_STATUS.md), [UI_GUIDELINES.md](UI_GUIDELINES.md), [ROADMAP.md](ROADMAP.md) и §§ 20, 30 и 37 [SPECIFICATION.md](SPECIFICATION.md). Для технических деталей используйте [GRAPHIC_APP_PLAN.md](GRAPHIC_APP_PLAN.md). Новые одиночные действия размещайте кнопкой в существующей панели.
- Следующая выдача с изменениями приложения будет **Stage 08 · Build 49**. Для запуска и приёмки используйте Swift Playgrounds на iPad.

## Принятая основа

- Multi предоставляет Union, Subtract, Intersect и XOR для двух видимых незаблокированных замкнутых фигур одного уровня. В Nodes доступны Convert to Path и Delete Point. Outline Stroke превращает обводку в редактируемый контур.
- Knife разрезает выделенный объект прямым жестом. Warp деформирует контур четырьмя угловыми ручками и фиксирует каждый жест одним Undo. Геометрия после Warp редактируется в Nodes. Владелец попросил убрать Simplify Path из приложения.
- Схема документа остаётся **v19** и читает v1–v18. Для сохранения и экспорта используется общий рендерер.

## Работа этапа 08

1. Сверить текущие `TextSettings.swift`, `TextInspector.swift` и `TextRenderer.swift` с § 20. Начать с проверки редактирования обычного текста и параметров типографики.
2. Добавить текст вдоль кривой и внутри фигуры. Проверить направление, метрики, сохранение, Undo/Redo и соответствие холста экспорту.
3. Подключить Convert Text to Path. Базовая проверка контура глифа Core Text уже проходит в Build 48. Проверить реальные строки, составные контуры букв и поведение для символов без векторного контура.
