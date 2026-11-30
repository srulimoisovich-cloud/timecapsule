# События TimeCapsule (ЛР7)

Тема SNS: `timecapsule-dev-events`. Подписки:

| Подписчик | Протокол | Raw message delivery | Фильтр | Кто обрабатывает |
| --- | --- | --- | --- | --- |
| `timecapsule-dev-mail` (SQS) | очередь | включён | нет, получает все события | `timecapsule-dev-mailer` |
| почта владельца | email | не поддерживается | `responsePayload.opened` с `exists` (`MessageBody`) | письмо о открытии |

Издатели: веб-приложение (`capsule.sealed`, роль `timecapsule-dev-app-role`, политика `timecapsule-dev-app-events`) и служба Lambda назначения OnSuccess функции `timecapsule-dev-opener` (запись о вызове, роль `timecapsule-dev-opener-role`).

## capsule.sealed

Публикуется из `src/events.php` в момент `Seal capsule`. Тело:

```json
{"type":"capsule.sealed","capsuleId":38,"userId":3,"openAt":"2026-11-30 21:59:00"}
```

- `type` - тип события, mailer выбирает обработчик по нему.
- `capsuleId`, `userId` - ключи в таблицах `capsules` и `users`.
- `openAt` - время открытия в UTC, строка как в базе.

Не передаём: текст капсулы, адрес получателя, название. Получатель и текст уведомления mailer берёт из базы по `capsuleId`. Так в очереди не остаются личные данные, а текст можно менять без изменения формата события.

## Запись о вызове timecapsule-dev-opener

Расписание `timecapsule-dev-open-capsules` (`rate(1 minute)`) вызывает opener асинхронно. Opener открывает капсулы с `open_at <= now` и возвращает `{"opened":[id, ...]}`. Служба Lambda публикует запись о вызове в тему:

```json
{"requestContext":{"requestId":"...","condition":"Success","approximateInvokeCount":1},
 "responsePayload":{"opened":[38,39]}}
```

Запись приходит после каждого успешного вызова, даже когда `opened` пуст: это раз в минуту. Mailer для каждого id создаёт строку в `notifications` ("Your capsule ... is now open."). Пустой массив фильтр почты не пропускает: проверено отдельной очередью с тем же фильтром (пустой `opened` не дошёл, `[7]` дошёл, `capsule.sealed` не дошёл). Поэтому отдельного поля `n` не добавляли.

## Очередь и идемпотентность

- Очередь `timecapsule-dev-mail`: `VisibilityTimeout` 60 с (6 x таймаут mailer 10 с), retention 1 день, `maxReceiveCount` 8, batch 1, окно 0, `MaximumConcurrency` 5, `ReportBatchItemFailures`.
- DLQ `timecapsule-dev-mail-dlq`: retention 4 дня.
- Mailer на каждое сообщение: `SELECT ... FROM capsules WHERE id = $1 FOR UPDATE`, затем `INSERT INTO notifications ... WHERE NOT EXISTS (капсула + текст)`. Повтор того же события даёт одну строку.
- Opener: `UPDATE ... WHERE opened_at IS NULL`, повтор ничего не меняет.
