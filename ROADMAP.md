# Curva — порядок разработки

Порядок и номера этапов взяты из § 37 исходного `SPECIFICATION.md`. Технические решения из `GRAPHIC_APP_PLAN.md` применяются с этой нумерацией. Этап 08 · Text Engine принят на Build 63. Stage 09 · Raster Engine принят на Build 74. Stage 10 · Advanced Image Editing принят на Build 93 с 55 PASS. Следующий этап — **11 · Image Intelligence**, начиная с Remove Background. [Отчёт Build 93](TEST_REPORT_STAGE_10_BUILD_93.txt) [Отчёт Build 74](TEST_REPORT_STAGE_09_BUILD_74.txt) · [Handoff](HANDOFF.md) · [Статус проекта](PROJECT_STATUS.md)

0. Technical Research — ограничения, API, зависимости, формат проекта, распространение.
1. Application Foundation — архитектура, модель, базовый UI.
2. Canvas & Rendering — координаты, масштаб, перемещение, рендеринг.
3. Object System — фигуры, выделение, трансформации.
4. Document & Layers — слои, группы, Artboards, сохранение, Undo/Redo.
5. Vector Engine — перо, Безье, узлы, карандаш, кисть, ластик.
6. Appearance — заливки, обводки, градиенты, эффекты, наложение.
7. Vector Geometry — булевы операции, преобразования, нож, упрощение, деформация.
8. Text Engine — типографика, текст вдоль кривой и внутри фигуры.
9. Raster Engine — импорт растра, обрезка, трансформации, базовая коррекция.
10. Advanced Image Editing — Curves, Levels, HSL, растровые маски, Lasso и Magic Wand. Художественные пресеты сняты после проверки Build 83.
11. Image Intelligence — удаление фона, ручные маски, векторизация.
12. Import & Export — SVG, PDF, PNG, JPEG, Clipboard.
13. Project Management — галерея, шаблоны, библиотека, локальное хранение, iCloud.
14. Optimization & Release — оптимизация, ошибки, тесты, TestFlight.
