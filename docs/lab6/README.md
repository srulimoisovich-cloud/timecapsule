# ЛР6. Масштабирование и балансировка нагрузки. ALB, Auto Scaling, DynamoDB (TimeCapsule)

- ФИО: Борденюк Иван (Bordeniuc Ivan)
- Группа: I2402
- Специальность: Informatică
- Уровень: продвинутый (Часть 1 + Часть 2, задания 1-7)
- Репозиторий: https://github.com/srulimoisovich-cloud/timecapsule (публичный)
- ADR: [0005. Сессии в DynamoDB, а не sticky](../adr/0005-session-storage.md)
- Схема: [arch.png](arch.png)
- Прошлые отчёты: [ЛР2](../../README.md), [ЛР3](../lab3/README.md), [ЛР4](../lab4/README.md), [ЛР5](../lab5/README.md)

## Коротко

Поднял ALB и группу Auto Scaling на двух зонах: сначала учебную на nginx (Часть 1), потом настоящую на приложении. Сессии перенёс из файлов на диске в DynamoDB, иначе вход слетает при смене сервера. На пике часть 1 дала 4 сервера, это максимум группы. Часть 2 выросла с 2 до 4. Каждая нагрузка длилась 10 минут. Стоимость не подсчитана: данных Cost Explorer в журнале нет.

Как сняты рисунки. Консоль AWS: настоящие снимки из Chrome (номер аккаунта и домашний IP закрыты). Терминал: настоящий вывод команд, нарисованный из логов. Схема нарисована руками по официальным иконкам.

Теги на всём: `Name`, `Project=timecapsule`, `Environment=dev`, `Owner=ivanbordeniuc`, `Lab=lab6`, плюс `Team=solo`, `Stack=php`.

| Ресурс | Имя / ID | Что это |
| --- | --- | --- |
| SG балансировщика части 1 | `lab6-lb` | 80 от 0.0.0.0/0 |
| SG учебных серверов | `lab6-nodes` | 80 только от `lab6-lb`, 22 только от `bastion-sg` |
| Целевая группа части 1 | `lab6-tg` | HTTP 80, `/health`, интервал 10 с, таймаут 2 с, 2/2 |
| Шаблон части 1 | `lab6-lt` | AL2023, `t3.micro`, nginx из user data, IMDSv2 |
| Группа части 1 | `lab6-asg` | 2/2/4, `public-a` + `public-b`, политика `lab6-scale-reqs` (50) |
| Балансировщик части 1 | `lab6-alb` | Internet-facing, `public-a` + `public-b` |
| SG балансировщика | `timecapsule-dev-alb-public-sg` | 80 от 0.0.0.0/0 |
| Таблица сессий | `timecapsule-dev-sessions` | ключ `id` (String), On-demand, TTL `expires` |
| Политика сессий | `timecapsule-dev-app-sessions` | GetItem, PutItem, UpdateItem, DeleteItem на эту таблицу, прикреплена к `timecapsule-dev-app-role` |
| Целевая группа | `timecapsule-dev-tg` | HTTP 80, `/health` приложения, интервал 10 с, 2/2 |
| Образ | `timecapsule-dev-app-lab6` (`ami-030393e7772a30970`) | снят с `app` после выпуска версии с сессиями в DynamoDB |
| Шаблон | `timecapsule-dev-app-lt` (`lt-0bde73f75e8c6d1c0`) | из образа, `t3.micro`, роль `timecapsule-dev-app-role`, SG `timecapsule-dev-web-sg` |
| Балансировщик | `timecapsule-dev-alb` | создан, удалён в конце (проверка удаления описана в итоге) |
| Группа | `timecapsule-dev-asg` | 2/2/4, `public-a` + `public-b`, политика `timecapsule-dev-scale-on-requests` (50) |

---

## Часть 1. Базовый уровень

Учебная группа на nginx, всё создано и удалено. Здесь только то, что делалось из CLI: группы безопасности, целевая группа и шаблон. Балансировщик, группа и политика масштабирования создавались в консоли.

### Задание 1. Балансировщик

Группы безопасности `lab6-lb` и `lab6-nodes` и целевая группа `lab6-tg` созданы из CLI, теги те же.

![SG](shots/lab6-sg6.jpg)

Группы и правила. В `lab6-nodes` HTTP только от `lab6-lb`, ssh только от `bastion-sg`.

![TG](shots/lab6-tg6.jpg)

Целевая группа с проверкой `/health` каждые 10 секунд.

![lab6-p1-alb-form-network](shots/lab6-p1-alb-form-network.jpg) и ![lab6-p1-alb-created](shots/lab6-p1-alb-created.jpg) балансировщик `lab6-alb` в двух публичных подсетях, listener HTTP:80 на `lab6-tg`.

Снимок Chrome не получен: 503 пустого ALB до создания группы в Части 1 не воспроизведён (Chrome не открыл http до нажатия Continue to site, ALB удалён). Ответ 503 зафиксирован в curl до создания группы. ответ сразу после создания, до группы: 503.

ответ: 503, потому что целевая группа пустая и исправных целей нет. Зачем две зоны: если одна зона падает, балансировщик работает из второй, а его узлы живут в двух подсетях сразу.

### Задание 2. Группа Auto Scaling

Шаблон `lab6-lt` без подсети: подсеть выбирает группа. Шаблон и его версия в CLI:

![LT](shots/lab6-lt6.jpg)

Версия 1 шаблона `lab6-lt`: AMI AL2023, `t3.micro`, `lab6-nodes`, IMDSv2 обязателен.

![lab6-p1-asg-capacity](shots/lab6-p1-asg-capacity.jpg) группа `lab6-asg` 2/2/4 из `lab6-lt`, `ELB health checks`, grace 300 с.

![lab6-p1-policy-created](shots/lab6-p1-policy-created.jpg) политика `lab6-scale-reqs`, target tracking по `Application Load Balancer request count per target`, цель 50, warmup 45 с.

![lab6-p1-targets-healthy](shots/lab6-p1-targets-healthy.jpg) обе цели `healthy`.

Снимки Части 1 (два сервера в ответе балансировщика) не получены: Chrome не открыл http до нажатия Continue to site, ALB Части 1 удалён до этого. Два разных сервера видны в снимках Части 2 (lab6-p2-served-a и lab6-p2-served-b, ip-10-3-0-182 в зоне 1a и ip-10-3-1-57 в зоне 1b).

ответ: ALB распределяет запросы между серверами группы. При повторных запросах отвечают то `ip-10-3-0-37` (зона 1a), то `ip-10-3-1-241` (зона 1b). Так показал curl после создания группы; снимка этого ответа нет. Группа Auto Scaling управляет количеством серверов и запускает их по шаблону. Целевая группа только список адресов, на которые балансировщик шлёт запросы, и проверка, живы ли они. В шаблоне нет подсети, потому что группа должна иметь возможность запускать сервер в любой из выбранных зон.

### Задание 3. Нагрузка

Нагрузка запускалась с ноутбука скриптом `files/load-lab6.sh`: три параллельных цикла `curl` на 600 секунд.

![lab6-p1-alarm-history](shots/lab6-p1-alarm-history.jpg) переход тревоги `AlarmHigh` в `ALARM`, время.

![lab6-p1-alarm-graph](shots/lab6-p1-alarm-graph.jpg) график `RequestCountPerTarget`.

![lab6-p1-activity-up](shots/lab6-p1-activity-up.jpg) вкладка `Activity`: группа выросла, в `Cause` причина.

![lab6-p1-activity-down](shots/lab6-p1-activity-down.jpg) группа вернулась к двум серверам.

ответ: на пике группа держала 4 сервера. Это максимум, заданный в группе (2/2/4), поэтому больше не запускается. `RequestCountPerTarget` считает запросы на одну цель, и после добавления двух серверов тот же поток делится на четыре цели, поэтому значение на цель падает (`lab6-p1-metric-drop`). По снимку нельзя отделить это падение от конца нагрузки в 05:08:29 UTC. Тайминги подтверждают документацию AWS: тревога на уменьшение ждёт около 15 минут низких значений, на увеличение срабатывает быстрее. Нагрузка шла с 04:58:29 до 05:08:29 UTC. `AlarmHigh` сработала в 05:03:54, через 5 мин 25 с после старта, и группа начала запуск в 05:04:06. `AlarmLow` сработала в 05:26:51, через 18 мин 22 с после конца нагрузки. Группа уменьшилась 4 → 3 в 05:26:51 и 3 → 2 в 05:28:49.

### Завершение Части 1

Группа `lab6-asg` удалена, балансировщик `lab6-alb` удалён, целевая группа, шаблон и две группы безопасности удалены. ![lab6-p1-cleanup-empty](shots/lab6-p1-cleanup-empty.jpg).

---

## Часть 2. Продвинутый уровень

Приложение уже хранит вложения в S3 и данные в RDS. Оставалось перенести сессии: без этого пользователь, вошедший на одном сервере, на другом не залогинен.

### Задание 4. Сессии в DynamoDB

Таблица `timecapsule-dev-sessions` (ключ `id`, String, On-demand, TTL по `expires`) создана из CLI. Для PHP-варианта `open_capsules_php_functional` ключ и атрибут TTL именно такие.

![DDB](shots/lab6-ddb6.jpg)

Таблица активна, TTL включён по атрибуту `expires`.

![IAM](shots/lab6-iam6.jpg)

Политика `timecapsule-dev-app-sessions` даёт ровно четыре действия на эту таблицу и прикреплена к роли `timecapsule-dev-app-role` рядом с политикой S3.

Код: `src/bootstrap.php`, функция `start_session()`. Вместо `session_save_path()` подключён `Aws\DynamoDb\SessionHandler`, клиент DynamoDB берёт регион из `AWS_REGION` и ключей не требует. Имя таблицы в `SESSIONS_TABLE` (в `.env.example` и в `.env` сервера). Коммит `2244630 sessions: keep login sessions in dynamodb`.

![deploy](shots/lab6-deploy6-run.jpg)

Выпуск на `app`: `init-db`, перезагрузка php-fpm, `/health` = 200 через базу, коммит на сервере совпадает с `main`.

![lab6-p2-session-item](shots/lab6-p2-session-item.jpg) элемент сессии в `Explore table items` (ID и CSRF закрыты). Точное число элементов сразу после входа пользователя не снималось. Проверка двумя запросами `GET /login` с одним cookie-файлом дала 1 элемент (`logs/session-check.txt`). После нагрузки части 2 в таблице 6673 элемента (`logs/ddb-count-p2.txt`). Вероятно, их создали запросы нагрузки без входа, но это отдельно не проверено. Просроченные элементы удаляет TTL по `expires`.

ответ: пользователь вошёл по адресам балансировщика и `app` в 06:00 UTC, и вход сохранился при смене сервера (задание 6). Сессии в файлах нельзя оставить, потому что каждый сервер будет держать свои файлы, и запрос на другой сервер не увидит вход. Node.js тут не при чём, в PHP `initialized: true` не нужен.

### Задание 5. Приложение в группе Auto Scaling

Образ `timecapsule-dev-app-lab6` (`ami-030393e7772a30970`) снят с `app` после выпуска. Перед снимком удалены `~/.pgpass` и файлы сессий из `storage/sessions/` (через `sudo`, файлы принадлежат apache). Первый снимок пришлось удалить и сделать заново: в нём остались старые файлы сессий.

![ami](shots/lab6-ami6.jpg)

Образ `available`, теги `Lab=lab6`, `Owner=ivanbordeniuc`.

![lt-app](shots/lab6-lt-app6.jpg)

Шаблон `timecapsule-dev-app-lt` из образа: роль приложения, SG `timecapsule-dev-web-sg` (HTTP только от `timecapsule-dev-alb-public-sg`, 22 от bastion, база доступна так же, как у `app`), IMDSv2.

![lab6-p2-alb-created](shots/lab6-p2-alb-created.jpg), ![lab6-p2-asg-capacity](shots/lab6-p2-asg-capacity.jpg), ![lab6-p2-policy-created](shots/lab6-p2-policy-created.jpg) балансировщик, группа и политика.

![lab6-p2-eip-released](shots/lab6-p2-eip-released.jpg) EIP освобождён, `app` остановлен. ![lab6-p2-web-sg-rules](shots/lab6-p2-web-sg-rules.jpg) в `web-sg` больше нет 80 от 0.0.0.0/0.

![lab6-p2-served-a](shots/lab6-p2-served-a.jpg), ![lab6-p2-served-b](shots/lab6-p2-served-b.jpg) два сервера в `Served by`, вход сохранён.

ответ: изменилось следующее. EIP больше не нужен, потому что вход к серверам идёт через балансировщик по DNS-имени, и адреса серверов меняются. У всех серверов одинаковые `.env` и секреты, потому что они запущены из одного образа и должны ходить в одну базу. Если базу остановить, `/health` вернёт 500: это видно в логе php-fpm при остановленной базе (`logs/session-check.txt`). Что цели станут `unhealthy` и группа начнёт менять серверы, не проверено. Сайт без базы всё равно не работает, поэтому это не баг, а ожидаемое поведение.

### Задание 6. Нагрузка на приложение

Нагрузка тем же скриптом на DNS `timecapsule-dev-alb`, пользователь в это время открывал капсулы и создал новую.

![lab6-p2-alarm-history](shots/lab6-p2-alarm-history.jpg), ![lab6-p2-activity](shots/lab6-p2-activity.jpg), ![lab6-p2-metric](shots/lab6-p2-metric.jpg) тревоги, `Activity` и метрика.

ответ: нет, не входил. После роста группы 2 → 4 (сигнал в 06:07:29 UTC) вход сохранился на новом сервере `ip-10-3-0-95`. Уменьшение группы в части 2 в журнале не зафиксировано, поэтому о нём ничего не утверждаю. Сессия лежит в DynamoDB, а не на сервере, поэтому смена сервера её не трогает. Единственное, что выкидывает из системы, это 15 минут простоя (`session_lifetime` 900 секунд).

### Задание 7. Архитектура и решение

Схема обновлена по образцу ЛР5: ALB и группа в двух публичных подсетях, таблица сессий снаружи VPC.

![arch](arch.png)

ADR: [0005. Сессии в DynamoDB, а не sticky](../adr/0005-session-storage.md). Сравнил три варианта: sticky sessions, таблица в RDS и DynamoDB.

---

## Грабли

- Первый снимок образа сделал до того, как удалил файлы сессий. `rm` от `ec2-user` не сработал: файлы принадлежат apache. Пришлось `sudo`, образ удалил и снял заново.
- В ЛР4 `sed -i` на `.env` сменил группу файла, и приложение дало 500. В этот раз строку `SESSIONS_TABLE` дописал через `sudo sh -c '... >>'`, файл остался с группой `apache` (проверил `ls -l`).
- `/health` при остановленной базе даёт 500 (`logs/session-check.txt`). Как это отражается на целях `unhealthy` и на группе, не проверено.
- Удаление `lab6-asg` через ForceDelete зависло примерно на 3 минуты, пока работали два экземпляра `lab6-node`. Помогло завершить их по ID и повторить удаление. Сама политика `lab6-scale-reqs` создалась с первого раза.

## Q&A

1. Путь запроса: браузер -> DNS `timecapsule-dev-alb` -> балансировщик на `timecapsule-dev-tg` -> один из серверов группы (nginx -> PHP-FPM) -> сессия читается из `timecapsule-dev-sessions` по cookie -> приложение шлёт SQL в `db.timecapsule.internal` (CNAME на `timecapsule-dev-rds`) по TLS.
2. Проверка балансировщика смотрит, отвечает ли цель на `/health` и можно ли слать ей запросы. Проверка группы Auto Scaling смотрит, нужно ли заменить сервер (ELB checks: если балансировщик считает цель нездоровой, группа её меняет). Первая решает, куда слать трафик, вторая решает, нужен ли новый сервер.
3. При отказе зоны `eu-central-1a` балансировщик и группа продолжают работать из `1b`. Но база `timecapsule-dev-rds` стоит в `1a`, без неё приложение не отвечает. Это тот же единственный узел, что в ЛР5.

Письменные ответы на вопросы заданий 1–7 даны в строках «ответ:» выше, здесь не дублирую.

## Итог

Построено: часть 1 (балансировщик `lab6-alb`, группа `lab6-asg` 2/2/4, политика, целевая группа, шаблон, две группы безопасности) и часть 2 (сессии в DynamoDB, образ и шаблон приложения, балансировщик и группа 2/2/4, политика). Часть 1 удалена по заданию. Из части 2 удалены балансировщик `timecapsule-dev-alb` и группа `timecapsule-dev-asg`; таблица сессий, политика, целевая группа, образ и шаблон оставлены. Проверка `describe` 2026-11-30 подтвердила отсутствие балансировщика и группы части 2; правило 80 с 0.0.0.0/0 на `web-sg` не найдено. Остановлены bastion и `app`, RDS переведена в остановку (`stopping`), EIP `3.122.199.17` освобождён. Стоимость не подсчитана: данных Cost Explorer нет.

## Ссылки

- [Target tracking в Auto Scaling](https://docs.aws.amazon.com/autoscaling/ec2/userguide/as-scaling-target-tracking.html)
- [TTL в DynamoDB](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/TTL.html)
- [Application Load Balancer: введение](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/introduction.html)
