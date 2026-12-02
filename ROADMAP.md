# Curva — порядок разработки

Порядок и номера этапов взяты из § 37 исходного `SPECIFICATION.md`. Технические решения из `GRAPHIC_APP_PLAN.md` применяются с этой нумерацией. Этап 07 · Vector Geometry принят на Build 48. Следующий этап — 08 · Text Engine. Состояние приёмки и ссылки на отчёты находятся в [PROJECT_STATUS.md](PROJECT_STATUS.md).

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
10. Advanced Image Editing — Curves, Levels, HSL, фильтры, маски, лассо, Magic Wand.
11. Image Intelligence — удаление фона, ручные маски, векторизация.
12. Import & Export — SVG, PDF, PNG, JPEG, Clipboard.
13. Project Management — галерея, шаблоны, библиотека, локальное хранение, iCloud.
14. Optimization & Release — оптимизация, ошибки, тесты, TestFlight.
