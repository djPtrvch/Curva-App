# Curva — передача к Stage 10 · Advanced Image Editing

## Приёмка Stage 09

**Stage 09 · Raster Engine завершён. Принята сборка 74.** Владелец подтвердил ручную проверку на iPad. Диагностика Swift Playgrounds на iPadOS 27.2.1 показала **48 PASS**, включая **Image adjustments round-trip** с `Matches original: true`. Layers и Inspector используют одну правую панель. [Отчёт Build 74](TEST_REPORT_STAGE_09_BUILD_74.txt) · [Архив Build 74](CURVA_STAGE_09_BUILD_74.zip)

## Основа для Stage 10

- Исходники находятся в `Curva.swiftpm`. Схема документа **v22** читает v1–v21. Image Adjustments хранит параметры и обход отдельно от исходного файла. Общий `SceneRenderer` применяет их на холсте, в миниатюрах и при экспорте.
- Прочитайте [AGENTS.md](AGENTS.md), [PROJECT_STATUS.md](PROJECT_STATUS.md), [UI_GUIDELINES.md](UI_GUIDELINES.md), [ROADMAP.md](ROADMAP.md) и §§ 14–15, 28, 30 и 37 [SPECIFICATION.md](SPECIFICATION.md). Детали конвейера и критерии проверок описаны в [GRAPHIC_APP_PLAN.md](GRAPHIC_APP_PLAN.md).
- Начните с **Curves, Levels и HSL**. Ведите параметры в модели изображения и применяйте через общий рендерер. Проверьте нейтральные значения, сброс и обход, Undo/Redo, сохранение и соответствие экспорту.
- Художественные пресеты сняты после проверки Build 83. После растровых масок следуют Lasso и Magic Wand. Удаление фона и векторизация запланированы на Stage 11. [Дорожная карта](ROADMAP.md)
