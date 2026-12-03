# События TimeCapsule

Все события проходят через тему SNS `timecapsule-dev-events` (eu-central-1). Издатель не знает, кто их получает: подписчики выбирают нужные события политикой фильтрации.

| Событие | Издатель | Как публикуется | Получатели |
| ------- | -------- | --------------- | ---------- |
| `capsule.sealed` | сервер приложения (`src/events.php`) | `sns:Publish` с ролью `timecapsule-dev-app-role-artiom` | очередь `timecapsule-dev-mail`, затем Lambda-функция `timecapsule-dev-mailer` |
| `capsules.opened` | Lambda-функция `timecapsule-dev-opener` | служба Lambda отправляет запись о вызове через назначение `OnSuccess` | почта (подписка email) |

## `capsule.sealed`

Публикуется, когда пользователь запечатал капсулу (`POST /capsules`), сразу после `INSERT` в `capsules`.

Тело сообщения (JSON):

```json
{
  "type": "capsule.sealed",
  "event_id": "9f1c2d6b0a4e4c8f8e7d3b2a1c0f9e8d",
  "occurred_at": "2026-12-04T10:15:00Z",
  "version": 1,
  "capsule_id": 42,
  "user_id": 7
}
```

| Поле | Тип | Зачем |
| ---- | --- | ----- |
| `type` | строка | тип события, по нему получатель понимает формат |
| `event_id` | строка, 32 hex-символа | уникальный id события. Mailer записывает его в `notifications.event_id` (UNIQUE), поэтому повторная доставка того же сообщения второе уведомление не создаёт |
| `occurred_at` | строка, ISO 8601 UTC | когда капсула запечатана (для журналов и отладки) |
| `version` | число | версия формата; при несовместимом изменении увеличивается |
| `capsule_id` | число | какую капсулу запечатали |
| `user_id` | число | владелец капсулы |

Атрибут сообщения: `type` (`String`) = `capsule.sealed`. По нему подписка очереди `timecapsule-dev-mail` пропускает только эти события (`FilterPolicyScope` = `MessageAttributes`, политика `{"type": ["capsule.sealed"]}`). Подписка очереди использует `Raw message delivery`, поэтому в теле сообщения SQS лежит этот JSON без обёртки SNS.

**Что в событие не входит и почему.** Название, текст и вложение капсулы, адрес получателя и время открытия mailer читает из базы по `capsule_id`. Сообщение хранится в очереди и DLQ до 4 и 14 дней и видно всем, у кого есть доступ к теме, очереди и журналам. Текст капсулы секретный до открытия, а адрес почты — персональные данные, поэтому им там не место. Кроме того, в базе всегда актуальные данные: если капсулу удалили до обработки, mailer увидит это и ничего не отправит. Пароли, токены и ключи в событиях не передаются никогда.

## `capsules.opened`

Lambda-функция `timecapsule-dev-opener` запускается раз в минуту расписанием EventBridge Scheduler `timecapsule-dev-open-capsules` (асинхронный вызов). Она открывает капсулы, время которых наступило, пишет уведомления «is now open» в `notifications` и возвращает список открытых капсул. Сама функция в SNS не публикует: после успешного вызова служба Lambda отправляет в тему запись о вызове (invocation record), где возвращённое значение лежит в `responsePayload`.

Запись о вызове, которую получает тема (сокращено):

```json
{
  "version": "1.0",
  "timestamp": "2026-12-04T10:20:01.123Z",
  "requestContext": {
    "requestId": "c0ffee00-1234-5678-9abc-def012345678",
    "functionArn": "arn:aws:lambda:eu-central-1:<account>:function:timecapsule-dev-opener:$LATEST",
    "condition": "Success",
    "approximateInvokeCount": 1
  },
  "requestPayload": { "...": "событие EventBridge Scheduler" },
  "responseContext": { "statusCode": 200, "executedVersion": "$LATEST" },
  "responsePayload": {
    "type": "capsules.opened",
    "opened_count": 1,
    "capsules": [
      {
        "capsule_id": 42,
        "title": "Letter to myself",
        "open_at": "2026-12-04T10:20:00Z",
        "opened_at": "2026-12-04T10:20:01Z"
      }
    ]
  }
}
```

| Поле `responsePayload` | Тип | Зачем |
| ---------------------- | --- | ----- |
| `type` | строка | всегда `capsules.opened` |
| `opened_count` | число | сколько капсул открыто в этом запуске, `0` если ни одной |
| `capsules[].capsule_id` | число | id открытой капсулы |
| `capsules[].title` | строка | название (для письма) |
| `capsules[].open_at`, `opened_at` | строка, ISO 8601 UTC | назначенное и фактическое время открытия |

У записи о вызове нет атрибутов сообщения. Поэтому:

- подписка очереди писем её не получает: фильтр `{"type": ["capsule.sealed"]}` по атрибутам не совпадает;
- почтовая подписка фильтрует по телу (`FilterPolicyScope` = `MessageBody`):

```json
{
  "responsePayload": {
    "type": ["capsules.opened"],
    "opened_count": [{ "numeric": [">", 0] }]
  }
}
```

Запись отправляется после каждого успешного вызова, то есть раз в минуту. Условие `opened_count > 0` отсекает пустые запуски, и письмо приходит только когда капсула действительно открылась. Адреса почты в `responsePayload` не попадают по той же причине, что и в `capsule.sealed`.

Повторы: уведомление об открытии пишется с `event_id` = `capsule.opened:<capsule_id>`, а `UPDATE ... WHERE opened_at IS NULL RETURNING` возвращает только капсулы, которые открыл именно этот вызов. Два одновременных запуска одну капсулу дважды не откроют.
