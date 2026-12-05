# ADR-0008. Как доставлять письма TimeCapsule получателям

- **Статус:** принято
- **Дата:** 2026-12-05
- **Специальность:** Informatică aplicată
- **Автор:** Zui Artiom

## 1. Контекст

После ЛР7 письмо о запечатывании капсулы готовит Lambda-функция `timecapsule-dev-mailer`, но настоящего письма нет. Функция ждёт `MAIL_DELAY_SECONDS` (3 с, «медленный почтовый сервер») и пишет строку в `notifications`. Страница уведомлений прямо говорила: «Nothing is delivered yet».

Замер до изменений (5 декабря 2026, [отчёт, задание B1](../individual/README.md#задание-b1-проблема)):

| Показатель | Значение |
| --- | --- |
| Уведомлений в `notifications` с 30.11 по 05.12 | 12 |
| Из них дошло до почты получателя | **0 (0 %)** |
| Время работы mailer на одно сообщение | 3 428 мс, из них 3 000 мс имитация |

Получатель капсулы (`recipient_email`) узнаёт о ней только если сам зайдёт в приложение под аккаунтом владельца, то есть никогда. Главная функция «капсулы для другого человека» не работает.

Ограничения: mailer работает в приватных подсетях без выхода в интернет (ADR-0006), у проекта нет своего домена (Route 53 после ЛР6 не восстанавливали), аккаунт общий с одногруппником и на Free Plan.

## 2. Решение

Письма отправляет **Amazon SES** (API v2, `SendEmail`) из той же функции `timecapsule-dev-mailer`:

- отправитель — проверенная в SES identity (адрес электронной почты), имя берётся из переменной окружения `MAIL_FROM`;
- права — отдельная политика `timecapsule-dev-app-ses-artiom`: только `ses:SendEmail`, только на эту identity и только с условием `ses:FromAddress` = этот адрес ([JSON](../individual/timecapsule-dev-app-ses-artiom.json)); политика прикреплена к роли функции `timecapsule-dev-mailer-role-artiom`;
- путь из приватной подсети — интерфейсный VPC endpoint `com.amazonaws.eu-central-1.email` с private DNS в подсети `private-a`, группа `timecapsule-dev-ses-endpoint-sg` пускает 443 только от `timecapsule-dev-lambda-sg`;
- идентификатор письма SES сохраняется в `notifications.email_message_id`, время — в `email_sent_at`; страница уведомлений показывает «Sent <время>» или «Not sent»;
- повтор SQS отправляет письмо только для строки без `email_message_id`: дубликатов нет, а неудачная отправка повторяется;
- тревога `timecapsule-dev-mail-stuck`: самое старое сообщение в `timecapsule-dev-mail` ждёт 120 с и дольше.

## 3. Рассмотренные варианты

1. **Оставить как есть.** Строка в `notifications` и надпись в приложении.
2. **Без нового сервиса: подписки Amazon SNS (ЛР7).** При регистрации или создании капсулы подписывать адрес получателя на тему `timecapsule-dev-events` с фильтром по атрибуту `recipient`. Публикует сервер приложения, у которого уже есть `sns:Publish`, VPC endpoint не нужен. Ещё один вариант без новых сервисов AWS — свой SMTP-код через внешний ящик (например, Gmail SMTP); он хуже SNS: пароль ящика на сервере и лимит около 500 писем в сутки.
3. **Amazon SES** (выбран).

## 4. Сравнение

Допущения для 10 000 активных пользователей в месяц: каждый запечатывает 3 капсулы, каждая капсула даёт 2 письма (запечатана и открыта): **60 000 писем в месяц**, средний размер письма 5 КБ (0,3 ГБ). Цены — eu-central-1, декабрь 2026: SES $0.10 за 1 000 писем[^ses-price]; интерфейсный VPC endpoint $0.012 в час на одну зону доступности и $0.01 за ГБ (AWS Price List API, `EUC1-VpcEndpoint-Hours`)[^pl-price]; SNS email $2.00 за 100 000 уведомлений, первые 1 000 бесплатно[^sns-price].

Расчёт для SES проверен в AWS Pricing Calculator[^calc]: регион Europe (Frankfurt), SES `À la carte` с 60 000 писем в месяц стоит **$6.00**, VPC (AWS PrivateLink) с 1 интерфейсным endpoint в 2 зонах и 0,3 ГБ трафика стоит **$17.52**, итого **$23.52 в месяц**. Вместе с Lambda (≈ $0.04) получается ≈ $23.6.

![AWS Pricing Calculator: SES $6.00 + VPC endpoint $17.52 = $23.52 в месяц](../individual/images/11-pricing-calculator.jpg)

| Критерий | Как есть | Без нового сервиса (SNS email) | Amazon SES |
| --- | --- | --- | --- |
| Стоимость в месяц при учебной нагрузке | $0 | $0 (меньше 1 000 писем) | Письма ≈ $0; endpoint $0.012 за каждый час работы. Практика: 6 писем ($0.0006) + ≈1 ч endpoint ($0.012). Если не удалять endpoint — $8.76 в месяц |
| Стоимость в месяц при 10 000 активных пользователей | $0 | 59 000 × $2/100 000 ≈ **$1.18** | 60 000 × $0.10/1 000 = $6.00 + endpoint в 2 зонах $17.52 + Lambda ≈ $0.04 ≈ **$23.6** |
| Что придётся поддерживать вам | Ничего, но функция не работает | Подписку на каждый адрес; получатель обязан нажать «Confirm subscription» в письме от AWS, иначе писем не будет; отписку и повторную подписку | Identity и (для продакшена) свой домен с DKIM/SPF/DMARC; заявку на выход из sandbox; доли bounce/complaint; endpoint |
| Скорость работы для пользователя | Ответ «Seal capsule» ≈ 0,3 с (асинхронно, ЛР7). Письма нет | Ответ тот же, письмо через секунды, но только после подтверждения подписки | Ответ тот же (320–380 мс в замере). Письмо пришло в ту же минуту, mailer тратит 168–181 мс вместо 3 428 мс |
| Безопасность и данные пользователей | Адрес хранится только в RDS | Адреса всех получателей хранятся в подписках темы; письмо от `no-reply@sns.amazonaws.com` со ссылкой отписки, похоже на рассылку | Права на одну identity и один `From`; трафик к SES не выходит из VPC; адрес и текст письма проходят через SES (eu-central-1) |
| Что придётся переписать при переезде из AWS | Ничего | Логику подписок и фильтров, публикацию событий | Одну функцию `send_email()` (≈15 строк) на SMTP или API другого провайдера; DNS-записи домена; убрать endpoint и политику |
| Сложность разработки и выпуска | Нет | Средняя: управление подписками при каждом новом получателе, письмо нельзя оформить | Низкая в коде (один вызов API), средняя в инфраструктуре: identity, политика, endpoint, sandbox |

## 5. Плюсы и минусы выбранного решения

**Плюсы**

1. Проблема решена числом: до изменений до почты дошло 0 из 12 уведомлений, после — 5 из 5 (получены в Gmail, папка «Спам»), ещё одно письмо SES принял после восстановления из DLQ — задания B3 и B4.
2. Mailer стал быстрее и дешевле: 168–181 мс на сообщение вместо 3 428 мс (в 19–20 раз меньше оплачиваемого времени Lambda), потому что имитация `sleep(3)` больше не нужна.
3. Письмо от адреса приложения с темой «TimeCapsule: <название>», без подписки со стороны получателя. В SNS получатель сначала должен подтвердить подписку[^sns-email].
4. Сбой SES не ломает приложение: при отключённой политике капсула запечатывается, уведомление в приложении есть, письмо ждёт в очереди и доходит после исправления (задание B4).
5. Минимальные права проверены на практике: без политики вызов падает с `AccessDeniedException ... not authorized to perform 'ses:SendEmail'`, с политикой отправка работает только от одного адреса.

**Минусы**

1. Письма попали в «Спам» Gmail (все 5 из 5). Причина — отправитель `@gmail.com` без своего домена: SES подписывает письмо своим доменом, а DMARC домена отправителя не проходит. AWS прямо предупреждает об этом при создании email identity[^ses-dmarc]. Исправляется только своим доменом с DKIM, а это Route 53 ($0.50 в месяц за зону) и сам домен.
2. VPC endpoint оплачивается за час существования: $0.012 × 730 ч = $8.76 в месяц на одну зону, $17.52 на две. При 10 000 пользователей endpoint дороже самих писем ($17.52 против $6.00). SNS email при той же нагрузке стоит ≈ $1.18.
3. Sandbox: не больше 200 писем в сутки, 1 письмо в секунду и только проверенные получатели[^ses-quotas]. Письмо на непроверенный адрес отклоняется, сообщение после 3 попыток уйдёт в DLQ. Для реальных пользователей нужна заявка на production access[^ses-sandbox].
4. Новые обязанности: следить за репутацией (bounce и complaint), иначе SES может приостановить отправку[^ses-reputation]; удалять endpoint в конце занятия.
5. Стандартная тревога Lambda `Errors` сбой не видит: функция возвращает `batchItemFailures` и формально завершается успешно (проверено в B4, тревога осталась `OK`). Нужна тревога по очереди, а она срабатывает с задержкой метрик SQS: в B4 — через 7,5 мин после первой ошибки.

## 6. Последствия

**Сбой из задания B4.** Если SES недоступен или у роли нет прав, пользователь продолжает работать: капсулы создаются, открываются, видны на стене, уведомление в приложении появляется со статусом «Not sent». Сообщение повторяется каждые 180 с, после 3 попыток лежит в `timecapsule-dev-mail-dlq` до 14 дней. Тревога `timecapsule-dev-mail-stuck` переходит в `ALARM`. После исправления сообщения возвращаются через `Start DLQ redrive`, письмо отправляется ровно один раз, статус меняется на «Sent». Если endpoint удалён, вызов SES из функции завершается по таймауту — поведение то же.

**Письма об открытии** пока идут старым путём ЛР7 (почтовая подписка SNS владельцу). Перевести их на SES — следующий шаг, тогда тот же код `send_email()` нужен в `timecapsule-dev-opener`.

**Когда пересмотреть решение.**

- Нагрузка вырастет так, что надо выходить из sandbox — сразу нужен свой домен с DKIM, иначе письма будут в спаме.
- Если писем меньше ≈ 175 000 в месяц, endpoint ($17.52) дороже самих писем. Тогда дешевле вынести отправку в отдельную функцию вне VPC (адрес и текст передать в событии) — endpoint не нужен, SES стоит только $0.10 за 1 000. Если в VPC появится NAT Gateway для других задач, endpoint тоже можно убрать.
- Если провайдер почты сменится, меняется только `send_email()`.

**Стал бы я платить сам?** При учебной нагрузке — нет, не с endpoint: $8.76 в месяц за 6 писем. Я бы вынес отправку из VPC (≈ $0 в месяц) или остался на SNS. С 10 000 пользователей — да: $23.6 в месяц (или ≈ $6 без endpoint) за письма, которые доходят без подтверждения подписки и выглядят как письма приложения, а не как рассылка AWS.

## 7. Основания

- [Условие индивидуальной работы](https://github.com/MSU-Courses/cloud-computing/tree/main/Lab/00_Individual_Work), [отчёт](../individual/README.md), [ADR-0006](0006-background-jobs.md).
- Pull requests: [timecapsule-mailer#1](https://github.com/hakonn5-cloud/timecapsule-mailer/pull/1), [timecapsule#1](https://github.com/hakonn5-cloud/timecapsule/pull/1).

[^ses-price]: Amazon Web Services (2026). _Amazon SES pricing_. Available at: https://aws.amazon.com/ses/pricing/
[^pl-price]: Amazon Web Services (2026). _AWS PrivateLink pricing_. Available at: https://aws.amazon.com/privatelink/pricing/ (часовая цена для EU (Frankfurt) — из AWS Price List API, `aws pricing get-products --service-code AmazonVPC`).
[^sns-price]: Amazon Web Services (2026). _Amazon SNS pricing_. Available at: https://aws.amazon.com/sns/pricing/
[^calc]: Amazon Web Services (2026). _AWS Pricing Calculator_. Available at: https://calculator.aws/
[^sns-email]: Amazon Web Services (2026). _Email notifications_. Amazon SNS Developer Guide. Available at: https://docs.aws.amazon.com/sns/latest/dg/sns-email-notifications.html
[^ses-dmarc]: Amazon Web Services (2026). _Complying with DMARC authentication protocol in Amazon SES_. Amazon SES Developer Guide. Available at: https://docs.aws.amazon.com/ses/latest/dg/send-email-authentication-dmarc.html
[^ses-quotas]: Amazon Web Services (2026). _Service quotas in Amazon SES_. Amazon SES Developer Guide. Available at: https://docs.aws.amazon.com/ses/latest/dg/quotas.html
[^ses-sandbox]: Amazon Web Services (2026). _Request production access (Moving out of the Amazon SES sandbox)_. Amazon SES Developer Guide. Available at: https://docs.aws.amazon.com/ses/latest/dg/request-production-access.html
[^ses-reputation]: Amazon Web Services (2026). _Sending review process FAQs_. Amazon SES Developer Guide. Available at: https://docs.aws.amazon.com/ses/latest/dg/faqs-enforcement.html
