# Curva — передача к Stage 10 · Advanced Image Editing

## Приёмка Stage 09

Владелец подтвердил ручную проверку **Stage 09 · Build 70** на iPad. Диагностика Swift Playgrounds на iPadOS 27.2.1 показала **47 PASS и 1 FAIL**, Compiler ≥ 6.2 · Swift language 5.x. Привязка углов, пропорциональное масштабирование, Crop, базовый растровый импорт и экспорт прошли проверку. В **Image adjustments round-trip** не прошло сравнение цвета при отключении коррекции. [Отчёт Build 70](TEST_REPORT_STAGE_09_BUILD_70.txt)

**Build 71** сравнивает три экспорта одного слоя: исходное состояние, активную коррекцию и сохранённый обход. В отчёте выводятся фактические RGBA. Код растровой коррекции прежний. Осталось запустить Build 71 в Swift Playgrounds на iPad и подтвердить **Image adjustments round-trip**. После этого зафиксировать принятую сборку и перейти к изменениям Stage 10. [Сценарий проверки](README.md#что-проверить-на-ipad) · `CURVA_STAGE_09_BUILD_71.zip`

## Основа для Stage 10

- Исходники находятся в `Curva.swiftpm`. Схема документа **v22** читает v1–v21. Image Adjustments хранит параметры и обход отдельно от исходного файла. Общий `SceneRenderer` применяет их на холсте, в миниатюрах и при экспорте.
- Прочитайте [AGENTS.md](AGENTS.md), [PROJECT_STATUS.md](PROJECT_STATUS.md), [UI_GUIDELINES.md](UI_GUIDELINES.md), [ROADMAP.md](ROADMAP.md) и §§ 14–15, 28, 30 и 37 [SPECIFICATION.md](SPECIFICATION.md). Детали конвейера и критерии проверок описаны в [GRAPHIC_APP_PLAN.md](GRAPHIC_APP_PLAN.md).
- Начните с **Curves, Levels и HSL**. Ведите параметры в модели изображения и применяйте через общий рендерер. Проверьте нейтральные значения, сброс и обход, Undo/Redo, сохранение и соответствие экспорту.
- Затем добавьте фильтры, растровые маски, Lasso и Magic Wand. Удаление фона и векторизация запланированы на Stage 11. [Дорожная карта](ROADMAP.md)
