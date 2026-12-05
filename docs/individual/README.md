# Индивидуальная работа. Настоящие письма TimeCapsule через Amazon SES

- **ФИО:** Zui Artiom
- **Группа:** IA2403
- **Специальность:** Informatică aplicată
- **Вариант:** B (продвинутый)
- **Сервис:** Amazon Simple Email Service (Amazon SES), API v2
- **Репозиторий:** [hakonn5-cloud/timecapsule](https://github.com/hakonn5-cloud/timecapsule) · код функции писем [hakonn5-cloud/timecapsule-mailer](https://github.com/hakonn5-cloud/timecapsule-mailer)
- **Регион:** eu-central-1 (Frankfurt)
- **Дата выполнения:** 5 декабря 2026 года
- **Условие:** [Индивидуальная работа](https://github.com/MSU-Courses/cloud-computing/tree/main/Lab/00_Individual_Work)
- **Pull requests:** [timecapsule-mailer#1 — отправка через SES](https://github.com/hakonn5-cloud/timecapsule-mailer/pull/1) · [timecapsule#1 — статус письма в приложении](https://github.com/hakonn5-cloud/timecapsule/pull/1)
- **Политика IAM:** [`timecapsule-dev-app-ses-artiom`](timecapsule-dev-app-ses-artiom.json)
- **Решение:** [ADR-0008: доставка писем](../adr/0008-email-delivery-ses.md) · [схема](images/architecture.svg)
- **Статус:** задания B1–B5 выполнены. В конце занятия VPC endpoint удалён, триггер очереди писем выключен, база и серверы остановлены.

## Как выполнялась работа

- Работа продолжает продвинутую часть ЛР7: приложение на одном сервере `timecapsule-dev-app`, фоновая работа — Lambda-функции через SNS и SQS ([ADR-0006](../adr/0006-background-jobs.md)).
- Ресурсы созданы IAM-пользователем в общем аккаунте одногруппника. Поэтому к именам IAM-ресурсов добавлен суффикс `-artiom` (как в ЛР6–ЛР7): политика называется `timecapsule-dev-app-ses-artiom`, а не `timecapsule-dev-app-ses`.
- Новые ресурсы получили теги `Project=timecapsule`, `Owner=artiom`, `Lab=individual`.
- Команды AWS CLI выполнялись в AWS CloudShell. Адрес электронной почты на скриншотах и номер аккаунта закрыты.

## Задание B1. Проблема

**Что плохо.** Капсулу можно создать для другого человека (`Recipient email`), но письма он не получает. После ЛР7 функция `timecapsule-dev-mailer` только имитирует почтовый сервер: ждёт `MAIL_DELAY_SECONDS` = 3 с и пишет строку в `notifications`. Получатель узнаёт о капсуле только если зайдёт под аккаунтом владельца. Страница уведомлений сама об этом пишет: «Emails the app would have sent. Nothing is delivered yet».

**Сценарий для повторения.** Войти в приложение, создать капсулу с `Recipient email` = свой ящик, открыть почту и страницу `Notifications`.

![Уведомление о капсуле «Before SES #1» есть только в приложении](images/01-before-notifications.png)

*Рисунок 1. Замер до изменений: капсула «Before SES #1» запечатана в 08:36, строка в `notifications` есть, письмо в ящик не пришло ни во «Входящие», ни в «Спам».*

**Метрика:** доля уведомлений, которые дошли до почтового ящика получателя. Это ровно то, что обещает приложение: «We will notify this address». Дополнительно — время работы mailer на одно сообщение (за него платим в Lambda).

| Метрика до изменений | Значение | Как измерено |
| --- | --- | --- |
| Уведомлений с 30.11 по 05.12 | 12 | `SELECT COUNT(*) FROM notifications` на сервере приложения |
| Из них дошло до ящика | **0 (0 %)** | ящик получателя; в коде отправки нет |
| Время mailer на сообщение | 3 428 мс (оплачено 3 765 мс) | строка `REPORT` в CloudWatch Logs |

> **Как вы поймёте, что сервис решил проблему? Почему именно эта метрика?**
>
> Проблема решена, если письмо о каждой новой капсуле оказывается в ящике получателя, то есть доля доставленных растёт с 0 % до 100 %. Метрика выбрана потому, что пользователю важен только факт письма в ящике: время ответа сайта ЛР7 уже исправила, а «строка в базе» ничего не говорит получателю. Сохранённый `email_message_id` показывает, что SES письмо принял, а финальную проверку делает ящик.

## Задание B2. Внедрение

![Схема TimeCapsule с Amazon SES](images/architecture.svg)

*Рисунок 2. Путь письма: «Seal capsule» → SNS → SQS → Lambda `timecapsule-dev-mailer` (приватная подсеть) → интерфейсный VPC endpoint `com.amazonaws.eu-central-1.email` → Amazon SES → почта получателя. Новое выделено красным.*

### Что сделано

1. **Identity SES.** В `Amazon SES → Identities → Create identity` создан тип `Email address` (адрес отправителя). AWS прислал письмо, ссылка в нём подтверждена — статус `Verified`. Аккаунт в sandbox, поэтому тот же адрес — единственный разрешённый получатель для проверок.

   ![Identity в статусе Verified](images/03-ses-identity-verified.png)

   *Рисунок 3. Проверенная email identity в `eu-central-1`.*

   ![Account dashboard SES: sandbox, лимиты, 6 отправленных писем](images/04-ses-account-sandbox.png)

   *Рисунок 4. Аккаунт в sandbox: 200 писем в сутки, 1 письмо в секунду. За занятие отправлено 6 писем.*

2. **Политика IAM** `timecapsule-dev-app-ses-artiom` ([JSON](timecapsule-dev-app-ses-artiom.json)): только действие `ses:SendEmail`, только ресурс `identity/<адрес отправителя>` и условие `ses:FromAddress` = этот адрес. Отправить письмо от другого имени или через другую identity функция не может. Политика прикреплена к роли функции `timecapsule-dev-mailer-role-artiom`: письма отправляет функция, а не сервер приложения, поэтому роль сервера не меняется. Ключей доступа нет — функция получает временные учётные данные роли.

   ![Роль mailer: две управляемые политики AWS и timecapsule-dev-app-ses-artiom](images/06-mailer-role-policies.png)

   *Рисунок 5. Политики роли `timecapsule-dev-mailer-role-artiom`.*

3. **Путь из приватной подсети.** У функции нет выхода в интернет (ADR-0006), а SES — публичный API. Варианты: NAT Gateway ($0.052 в час + трафик) или интерфейсный VPC endpoint ($0.012 в час на зону). Выбран endpoint `timecapsule-dev-ses-endpoint` для сервиса `com.amazonaws.eu-central-1.email`, одна подсеть `private-a` (функция из `private-b` ходит к нему внутри VPC), `Private DNS` включён — имя `email.eu-central-1.amazonaws.com` внутри VPC указывает на endpoint, код менять не нужно. Группа `timecapsule-dev-ses-endpoint-sg` пускает TCP 443 только от `timecapsule-dev-lambda-sg`.

   ![VPC endpoint com.amazonaws.eu-central-1.email в статусе Available](images/05-vpc-endpoint.png)

   *Рисунок 6. Интерфейсный endpoint: одна подсеть, private DNS для `email.eu-central-1.amazonaws.com`.*

   ```bash
   aws ec2 create-vpc-endpoint --vpc-endpoint-type Interface \
     --vpc-id <timecapsule-dev-vpc> --service-name com.amazonaws.eu-central-1.email \
     --subnet-ids <private-a> --security-group-ids <timecapsule-dev-ses-endpoint-sg> \
     --private-dns-enabled \
     --tag-specifications 'ResourceType=vpc-endpoint,Tags=[{Key=Name,Value=timecapsule-dev-ses-endpoint},{Key=Project,Value=timecapsule},{Key=Owner,Value=artiom},{Key=Lab,Value=individual}]'
   ```

4. **Код функции** ([PR timecapsule-mailer#1](https://github.com/hakonn5-cloud/timecapsule-mailer/pull/1)). Имитация `time.sleep(MAIL_DELAY_SECONDS)` удалена. Функция пишет строку в `notifications` (как в ЛР7), вызывает `sesv2.send_email()` и сохраняет `MessageId` в `notifications.email_message_id`. Повторное сообщение SQS отправляет письмо только для строки без `email_message_id`: дубликатов нет, а неудачная отправка повторяется. Ошибка SES попадает в `batchItemFailures`, сообщение возвращается в очередь. `boto3` уже есть в среде Lambda Python 3.12, в пакет его не кладу.

5. **Код приложения** ([PR timecapsule#1](https://github.com/hakonn5-cloud/timecapsule/pull/1)). В `database/schema.sql` добавлены колонки `email_message_id` и `email_sent_at`. На странице `Notifications` новая колонка `E-mail`: «Sent <время>» или «Not sent».

6. **Переменные окружения.** Функция берёт адрес отправителя из `MAIL_FROM`, а необязательный набор конфигурации — из `SES_CONFIGURATION_SET`. Регион и адрес API SES SDK берёт из среды Lambda (`AWS_REGION`), внутри VPC он разрешается в endpoint. `MAIL_DELAY_SECONDS` удалена. Остальные переменные (подключение к RDS) не менялись.

7. **Выпуск** — тем же способом, что в ЛР7. Оба PR слиты в `main`. Сервер приложения: `git pull --ff-only origin main`, `php bin/init-db.php` (миграция, `Database is ready`), `systemctl reload php-fpm`, `/health` → `{"status":"ok","db":"ok"}`. Функция: в CloudShell `git clone` ветки `main`, `pip install -r requirements.txt -t package`, zip, `aws lambda update-function-code`, затем `update-function-configuration` с `MAIL_FROM`.

> **Какую работу сервис теперь выполняет вместо вашего кода или вместо вас? Какие обязанности, наоборот, добавились?**
>
> SES делает всё, что требует почтовый сервер: SMTP-соединения с почтой получателя, очереди и повторы доставки, подпись DKIM своим доменом, IP-адреса с репутацией, учёт bounce и жалоб. Свой Postfix на EC2 пришлось бы поддерживать и выпрашивать снятие блокировки порта 25. Добавились обязанности: держать identity проверенной, для реальных пользователей — выйти из sandbox и настроить свой домен с DKIM/SPF/DMARC, следить за долей bounce и жалоб, оплачивать и удалять VPC endpoint, следить за очередью писем.

## Задание B3. Результат: замер после изменений

Тот же сценарий, что в B1: 5 капсул «After SES #1…#5» с получателем = проверенный адрес (первая через форму, остальные отправкой той же формы).

![Уведомление «After SES #1» со статусом Sent](images/02-after-first-email.png)

*Рисунок 7. После выпуска: у «After SES #1» в колонке `E-mail` — «Sent 5 Dec 2026, 08:38», у «Before SES #1» — «Not sent».*

| Метрика | До (B1) | После (B3) |
| --- | --- | --- |
| Писем, дошедших до ящика | 0 из 12 (0 %) | **5 из 5 (100 %)**, все в папке «Спам» Gmail |
| `MessageId` от SES сохранён | — | 5 из 5 |
| Время mailer на сообщение | 3 428 мс | 168–181 мс (тёплый запуск), 2 608 мс (холодный: импорт `boto3`, подключение к RDS и SES) |
| Оплаченное время Lambda на письмо | 3 765 мс | 169–182 мс |
| Ответ «Seal capsule» | ≈ 0,3 с | 320–380 мс (без изменений: письмо асинхронное) |
| Задержка «запечатал → письмо в ящике» | письма нет | в пределах той же минуты (08:38 в приложении и в Gmail) |

Все письма попали в «Спам»: отправитель — адрес `@gmail.com`, а SES подписывает письмо доменом `amazonses.com`, поэтому DMARC домена отправителя не проходит. AWS предупреждает об этом при создании email identity. Это минус решения, он разобран в ADR-0008: нужен свой домен с DKIM.

## Задание B4. Сбой сервиса

**Как сломал.** Отсоединил политику от роли функции:

```bash
aws iam detach-role-policy --role-name timecapsule-dev-mailer-role-artiom \
  --policy-arn arn:aws:iam::<account-id>:policy/timecapsule-dev-app-ses-artiom
```

**Что видит пользователь.** Создал капсулу «SES failure test». Запечатывание прошло как обычно (339 мс), капсула открывается, стена и список работают. В `Notifications` уведомление есть, но в колонке `E-mail` — «Not sent». Письма в ящике нет.

![Уведомление SES failure test со статусом Not sent](images/07-failure-notifications.png)

*Рисунок 8. Во время сбоя: новое уведомление «Not sent», предыдущие письма — «Sent».*

![Капсула SES failure test запечатана](images/08-failure-capsule-sealed.png)

*Рисунок 9. Капсула создана и запечатана, хотя SES недоступен.*

**Что происходит внутри.** Mailer записал строку и получил от SES `AccessDeniedException: ... is not authorized to perform 'ses:SendEmail' on resource 'arn:aws:ses:eu-central-1:<account-id>:identity/<адрес>'`. Сообщение вернулось в очередь, повторы шли каждые 180 с (таймаут видимости): ошибки в 06:39:28, 06:42:28 и 06:45:28 UTC. После третьей попытки сообщение ушло в `timecapsule-dev-mail-dlq` (06:48:30).

**Как узнать раньше пользователя.** Сначала создал тревогу на метрику `Errors` функции — она осталась `OK`. Причина: функция возвращает `batchItemFailures` и формально завершается успешно, поэтому `Errors` = 0 (в ADR-0006 я считал иначе, это была ошибка). Рабочая тревога — `timecapsule-dev-mail-stuck`: `ApproximateAgeOfOldestMessage` очереди `timecapsule-dev-mail` ≥ 120 с за 1 минуту. Она перешла в `ALARM` в 06:46:58 — через 7,5 мин после первой ошибки, но раньше, чем письмо ушло в DLQ. Задержка — это задержка метрик SQS. Быстрее сработал бы фильтр метрик по строке `ERROR` в журнале функции.

![Тревога timecapsule-dev-mail-stuck в состоянии ALARM](images/09-alarm-mail-stuck.png)

*Рисунок 10. Возраст самого старого сообщения вырос до ~6 мин, тревога в `ALARM`.*

**Восстановление.** Вернул политику и запустил `start-message-move-task` из DLQ в основную очередь. Через несколько секунд в журнале появилось `SES message 010701a244f6f52d-...`, статус уведомления сменился на «Sent 5 Dec 2026, 08:49». Второго уведомления не появилось: строка уже была, функция только отправила письмо и записала `email_message_id`.

![После redrive все уведомления Sent](images/10-after-redrive-notifications.png)

*Рисунок 11. После восстановления: «SES failure test» отправлено в 08:49, повторной строки нет.*

> **Какие функции приложения зависят от сервиса, а какие нет? Как узнать о сбое раньше пользователя?**
>
> От SES зависит только письмо получателю о запечатанной капсуле. Регистрация, вход, создание и открытие капсул, вложения в S3, стена и список уведомлений внутри приложения от SES не зависят и во время сбоя работали. Письмо не теряется: оно ждёт в очереди и в DLQ до 14 дней и уходит после исправления. Узнать о сбое раньше пользователя помогает тревога на возраст сообщений в очереди писем (`timecapsule-dev-mail-stuck`) или на непустую DLQ; тревога на `Errors` Lambda здесь не работает.

## Задание B5. Обоснование

Решение, сравнение трёх вариантов (как есть, подписки SNS, SES) по семи критериям, расчёт для 10 000 пользователей, плюсы и минусы — в [ADR-0008](../adr/0008-email-delivery-ses.md).

Коротко: при 10 000 пользователей (60 000 писем в месяц) SES с endpoint в двух зонах стоит ≈ $23.6 в месяц (AWS Pricing Calculator: SES $6.00 + endpoint $17.52, скриншот ниже, плюс Lambda ≈ $0.04), подписки SNS ≈ $1.18, но SNS требует, чтобы каждый получатель подтвердил подписку, и шлёт письма от имени AWS. Главные минусы SES в моём развёртывании — endpoint дороже самих писем и попадание в спам без своего домена.

![AWS Pricing Calculator: SES и VPC endpoint в eu-central-1](images/11-pricing-calculator.jpg)

*Рисунок 12. Оценка в AWS Pricing Calculator для 10 000 пользователей: $23.52 в месяц.*

> **Стали бы вы внедрять этот сервис, если бы платили за аккаунт сами? При какой нагрузке ваш ответ изменится?**
>
> При учебной нагрузке — не в таком виде: endpoint стоит $8.76 в месяц ради нескольких писем. Я бы вынес отправку в функцию вне VPC (тогда SES стоит только $0.10 за 1 000 писем, то есть почти $0) или остался на подписках SNS. Когда пользователей тысячи и письма уходят людям без аккаунта, SNS не подходит (подтверждение подписки, письма от AWS), и SES оправдан. Endpoint начинает окупаться, только если в VPC без него нельзя или писем больше ≈ 175 000 в месяц ($17.52 = стоимость 175 000 писем).

## Контрольные вопросы

1. **Какую проблему TimeCapsule решил сервис и чем это подтверждается?**
   Получатель капсулы не получал письмо: доставлено было 0 из 12 уведомлений, mailer только ждал 3 с и писал строку в базу. После внедрения SES письма дошли 5 из 5, у каждого уведомления сохранён `MessageId` SES, а mailer работает 168–181 мс вместо 3 428 мс. Подтверждение — таблица B3, журнал функции, `Account dashboard` SES (6 отправленных) и письма в ящике.

2. **Какие обязанности перешли к AWS, а какие добавились вам?**
   AWS делает доставку по SMTP, повторы, репутацию IP-адресов, подпись DKIM и учёт bounce/жалоб — свой почтовый сервер не нужен. Мне добавились: проверенная identity, выход из sandbox и свой домен с DKIM/SPF/DMARC для реальных пользователей (иначе спам), контроль bounce/complaint, политика с минимальными правами, оплата и удаление VPC endpoint, тревога на очередь писем.

3. **Что придётся переделать, если отказаться от сервиса или перейти к другому провайдеру?**
   В коде — только функцию `send_email()` в mailer (около 15 строк): заменить вызов `sesv2.send_email` на SMTP или API другого провайдера; очередь, повторы, `email_message_id` и страница уведомлений останутся. В инфраструктуре — удалить identity, политику `timecapsule-dev-app-ses-artiom` и VPC endpoint, перенести DNS-записи домена (DKIM, SPF) на нового провайдера. Если новый провайдер вне AWS, функции понадобится выход в интернет (NAT Gateway) или отправка вне VPC.

## Завершение работы

В конце занятия 5 декабря 2026:

- VPC endpoint `timecapsule-dev-ses-endpoint` удалён (почасовой). Группа `timecapsule-dev-ses-endpoint-sg`, политика, identity и тревога оставлены для защиты: они бесплатны (тревога — в пределах бесплатных 10).
- Триггер SQS у `timecapsule-dev-mailer` выключен, RDS `timecapsule-dev-rds`, `timecapsule-dev-app` и `timecapsule-dev-bastion` остановлены.
- Временные правила Security Group для моего IP удалены.

Для защиты: запустить RDS и серверы, создать endpoint командой из задания B2 (≈ 2 мин до `Available`), включить триггер очереди, открыть свой IP в `web-sg`. После защиты удалить всё с тегом `Project=timecapsule` и через день проверить `Billing and Cost Management`.
