# Curva — передача к Stage 11 · Image Intelligence

## Приёмка Stage 10

**Stage 10 · Advanced Image Editing завершён. Принята сборка 93.** Владелец подтвердил ручную работу на iPad. Диагностика Swift Playgrounds на iPadOS 27.2.1 дала **55 PASS**, Compiler ≥ 6.2 · Swift language 5.x. Среди пройденных проверок Advanced image adjustments, Raster mask round-trip, Raster mask handles, Raster lasso round-trip, Magic Wand and magnetic edges, Raster selection clipboard и Raster selection undo and redo. [Отчёт с iPad](TEST_REPORT_STAGE_10_BUILD_93.txt) · [Архив Build 93](CURVA_STAGE_10_BUILD_93.zip)

В Build 93 Curves, Levels и HSL используют общий рендерер. Lasso по умолчанию рисует свободно и имеет два переключателя, Polygonal и Magnetic. Wand выделяет смежные области похожего цвета. Оба инструмента поддерживают редактирование выделения, копирование в слой, вырезание, вставку и удаление. Undo возвращает контур выделения. Художественные пресеты сняты по решению владельца. Схема v32 читает v1–v31.

## Следующий этап

1. **Remove Background.** Проверьте локальную сегментацию Vision на iPad, затем примените результат одним нажатием как редактируемую альфа-маску. Сохраняйте исходный растр и учитывайте Crop, поворот, отражение и существующее покрытие маски.
2. **Ручная доработка.** Добавьте уточнение видимой области и восстановление краёв. Используйте предпросмотр во время жеста и одну операцию Undo на завершённый жест.
3. **Image Trace.** Переведите результат в редактируемые векторные контуры с сохранением отверстий. Проверьте повторное открытие и экспорт.

Сверьте [AGENTS.md](AGENTS.md), [UI_GUIDELINES.md](UI_GUIDELINES.md), [ROADMAP.md](ROADMAP.md), разделы 16, 17 и 37 [SPECIFICATION.md](SPECIFICATION.md) и раздел 5 [GRAPHIC_APP_PLAN.md](GRAPHIC_APP_PLAN.md). Ведите Stage 11 в отдельном чате по правилам проекта.

## Как продолжить или восстановить проект

Рабочая ветка проекта на GitHub — `fix/stage-09-inspector` в репозитории `djPtrvch/Curva-App`. Клонируйте ветку и прочитайте `AGENTS.md`, `PROJECT_STATUS.md` и этот файл. Исходники находятся в `Curva.swiftpm`.

```sh
git clone --branch fix/stage-09-inspector https://github.com/djPtrvch/Curva-App.git
```

Коммит `953b29a3d12de5fd3a172b091f30e42a1f63a0eb` содержит исходники вручную проверенной сборки. Текущий архив передачи дополнен отчётом и документами приёмки. Сравнение исходников с этим коммитом подтверждает неизменность пакета.

**Stage 09 · Raster Engine завершён, принята сборка 74** с 48 PASS. [Отчёт Build 74](TEST_REPORT_STAGE_09_BUILD_74.txt)
