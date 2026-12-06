# Hands-on: обложка капсулы по серии кадров (Rekognition DetectFaces + Lambda)

Автор: Bordeniuc Ivan, I2402. Регион `eu-central-1`. Время: около 25 минут. Стоимость: доли цента (около 100 вызовов DetectFaces, это укладывается в бесплатный уровень).

## Цель

Из серии 4-5 кадров выбрать лучший для обложки капсулы. Оценка идёт по четырём признакам, которые возвращает `DetectFaces`: резкость, яркость, улыбка, открытые глаза. Выбор делает Lambda `ind-cover-pick`. Кадры не лежат ни в каком хранилище: они уходят base64 внутри запроса `aws lambda invoke`.

## Что получится в конце

- Роль `ind-cover-pick-role`: может только `rekognition:DetectFaces` и писать логи. Доступа к S3 нет.
- Функция `ind-cover-pick`, которая возвращает JSON с рейтингом кадров.
- Таблица в терминале: кто победил и почему (рисунок 3).
- Четыре проверки "что будет, если": PDF вместо JPG, кадр без лица, слишком большой запрос, нет прав.

Основа: руководство AWS "Detecting faces in an image"[^1] и справка по `aws lambda invoke`[^2]. Сценарий (серия кадров, оценка, Lambda без S3, base64 в запросе) мой.

## Перед началом

1. Консольный пользователь с правами на IAM, Lambda, CloudWatch Logs и Rekognition.
2. Консоль в регионе **Europe (Frankfurt) eu-central-1**.
3. Бюджет `ZeroSpend` из ЛР2 включён.
4. Все команды выполняются в **AWS CloudShell** (значок `>_` в верхней панели консоли). Ключи доступа не нужны: CloudShell работает под вашим консольным пользователем.
5. Имена ресурсов начинаются с `ind-`, тег `Lab=individual`.

Лица: только общественное достояние. Кадры серии это фото астронавтки Sally Ride, NASA (Public domain, Wikimedia Commons). Таблица источников в конце файла.

## Часть 1. Кадры

**Шаг 1.1.** Создайте папку и скачайте пять кадров (ширина 1024 px, это уменьшенные копии оригиналов с Commons).

```bash
mkdir -p ~/cover && cd ~/cover
get() { curl -sL -A "student-lab/1.0" -o "$1" "https://commons.wikimedia.org/wiki/Special:FilePath/$2?width=1024"; }
get frame1.jpg "S07-02-007_-_STS-007_-_Mission_Specialist_(MS)_Ride_on_aft_flight_deck_-_DPLA_-_afdb730fcf3edd3517094609e507e141.jpg"
get frame2.jpg "S07-02-031_-_STS-007_-_Mission_Specialist_(MS)_Ride_on_aft_flight_deck_-_DPLA_-_81b5e65484920e048f1da80d496237c2.jpg"
get frame3.jpg "STS-7_-_Sally_Ride,_first_American_woman_in_space,_during_STS-7_mission_(s07-31-1603).jpg"
get frame4.jpg "Dr._Sally_Ride_in_Space_Shuttle_cockpit_on_mission_STS-7_(1983)_with_three_levitating_calculators_HP-41C.jpg"
get frame5.jpg "Ride_on_the_Flight_Deck_-_GPN-2000-001083.jpg"
get noface.jpg "S07-14-607_-_STS-007_-_Mission_Specialist_(MS)_Ride_conducts_CFES_experiment_on_middeck_-_DPLA_-_a792f817182427bac93e452ec797e085.jpg"
ls -l *.jpg
```

**Шаг 1.2.** Проверьте, что это JPEG, а не страница с ошибкой.

```bash
file *.jpg
```

Ожидается `JPEG image data` у всех шести файлов. Если там `HTML document`, Commons ответил `429 Too Many Requests`: подождите минуту и повторите `get` для этого файла.

`noface.jpg` это кадр, где лицо повёрнуто от камеры. Он нужен для проверки "кадр без лица".

## Часть 2. Роль без доступа к S3

**Шаг 2.1.** Задайте переменные.

```bash
export AWS_REGION=eu-central-1 AWS_DEFAULT_REGION=eu-central-1
ACC=$(aws sts get-caller-identity --query Account --output text)
TAGS="Key=Lab,Value=individual Key=Name,Value=ind-cover-pick"
```

**Шаг 2.2.** Доверие: роль может принять только сервис Lambda. Политика: одно действие.

```bash
cat > trust.json <<'J'
{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"lambda.amazonaws.com"},"Action":"sts:AssumeRole"}]}
J
cat > policy.json <<'J'
{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":"rekognition:DetectFaces","Resource":"*"}]}
J
```

`Resource` здесь `*`, потому что у `DetectFaces` нет ресурса, на который можно сузить политику.

**Шаг 2.3.** Создайте роль и политику, подключите их и логи.

```bash
aws iam create-role --role-name ind-cover-pick-role --assume-role-policy-document file://trust.json --tags $TAGS >/dev/null
aws iam create-policy --policy-name ind-cover-pick-detectfaces --policy-document file://policy.json --tags $TAGS >/dev/null
aws iam attach-role-policy --role-name ind-cover-pick-role --policy-arn arn:aws:iam::$ACC:policy/ind-cover-pick-detectfaces
aws iam attach-role-policy --role-name ind-cover-pick-role --policy-arn arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole
```

**Шаг 2.4.** Группа логов с тегом и сроком хранения (иначе Lambda создаст её сама, без тега и бессрочную).

```bash
aws logs create-log-group --log-group-name /aws/lambda/ind-cover-pick --tags Lab=individual,Name=ind-cover-pick
aws logs put-retention-policy --log-group-name /aws/lambda/ind-cover-pick --retention-in-days 7
```

Рисунок 1: роль в консоли, вкладка Permissions (две политики, S3 нет).
![Роль ind-cover-pick-role: AWSLambdaBasicExecutionRole и своя политика с DetectFaces](shots/c02_role_permissions.png)

## Часть 3. Функция

**Шаг 3.1.** Код. Оценка: резкость 40%, открытые глаза 25%, улыбка 20%, яркость 15% (лучше всего около 60). Главным считается самое крупное лицо в кадре.

```bash
cat > handler.py <<'P'
import base64
import boto3
from botocore.exceptions import ClientError

rek = boto3.client("rekognition")


def score(face):
    q = face["Quality"]
    smile = face["Smile"]["Confidence"] if face["Smile"]["Value"] else 0.0
    eyes = face["EyesOpen"]["Confidence"] if face["EyesOpen"]["Value"] else 0.0
    bright_ok = max(0.0, 100 - abs(q["Brightness"] - 60) * 2)
    return round(0.40 * q["Sharpness"] + 0.15 * bright_ok + 0.25 * eyes + 0.20 * smile, 1)


def handler(event, context):
    ranking, skipped, errors = [], [], []
    for f in event.get("frames", []):
        name = f.get("name", "?")
        try:
            data = base64.b64decode(f["b64"])
            res = rek.detect_faces(Image={"Bytes": data}, Attributes=["ALL"])
        except ClientError as e:
            errors.append({"name": name, "error": e.response["Error"]["Code"],
                           "message": e.response["Error"]["Message"][:160]})
            continue
        faces = res["FaceDetails"]
        if not faces:
            skipped.append({"name": name, "reason": "no face"})
            continue
        face = max(faces, key=lambda x: x["BoundingBox"]["Width"] * x["BoundingBox"]["Height"])
        q = face["Quality"]
        ranking.append({"name": name, "score": score(face),
                        "sharpness": round(q["Sharpness"], 1), "brightness": round(q["Brightness"], 1),
                        "smile": face["Smile"]["Value"], "eyes_open": face["EyesOpen"]["Value"],
                        "faces": len(faces)})
    ranking.sort(key=lambda r: r["score"], reverse=True)
    return {"best": ranking[0]["name"] if ranking else None,
            "ranking": ranking, "skipped": skipped, "errors": errors}
P
zip -q ind-cover-pick.zip handler.py
```

**Шаг 3.2.** Создайте функцию. Пауза в 10 секунд нужна: новая роль доезжает до Lambda не сразу (без паузы будет `The role defined for the function cannot be assumed by Lambda`).

```bash
sleep 10
aws lambda create-function --function-name ind-cover-pick --runtime python3.12 \
  --role arn:aws:iam::$ACC:role/ind-cover-pick-role --handler handler.handler \
  --zip-file fileb://ind-cover-pick.zip --timeout 30 --memory-size 256 \
  --tags Lab=individual,Name=ind-cover-pick --query '[FunctionName,State]' --output text
aws lambda wait function-active-v2 --function-name ind-cover-pick
```

Ожидается `ind-cover-pick  Pending`, затем команда `wait` завершается без вывода.

Рисунок 2: функция в консоли Lambda (Configuration, Permissions: роль, Tags: `Lab`).
![Функция ind-cover-pick в консоли Lambda (идентификатор аккаунта закрашен)](shots/c01_lambda_overview.png)

## Часть 4. Главный шаг: рейтинг серии

**Шаг 4.1.** Два маленьких помощника: один собирает payload, второй печатает ответ таблицей.

```bash
cat > make_payload.py <<'P'
import base64, json, os, sys
out, files = sys.argv[1], sys.argv[2:]
frames = [{"name": os.path.basename(f), "b64": base64.b64encode(open(f, "rb").read()).decode()} for f in files]
json.dump({"frames": frames}, open(out, "w"))
print("%s: %d frames, %.2f MB" % (out, len(frames), os.path.getsize(out) / 1e6))
P
cat > show.py <<'P'
import json, sys
d = json.load(open(sys.argv[1]))
print("best:", d["best"])
for i, r in enumerate(d["ranking"], 1):
    print("%d. %-17s score=%-5s sharp=%-5s bright=%-5s smile=%-5s eyes=%s" % (i, r["name"], r["score"], r["sharpness"], r["brightness"], r["smile"], r["eyes_open"]))
for s in d["skipped"]:
    print("-  %-17s skipped: %s" % (s["name"], s["reason"]))
for e in d["errors"]:
    print("!  %-17s %s: %s" % (e["name"], e["error"], e["message"][:70]))
P
cat > invoke.sh <<'P'
#!/usr/bin/env bash
rm -f out.json
python3 make_payload.py payload.json "$"
aws lambda invoke --function-name ind-cover-pick --cli-binary-format raw-in-base64-out \
  --payload fileb://payload.json out.json --query '[StatusCode,FunctionError]' --output text || exit 1
python3 show.py out.json
P
chmod +x invoke.sh
```

**Шаг 4.2.** Вызов на пяти кадрах.

```bash
./invoke.sh frame1.jpg frame2.jpg frame3.jpg frame4.jpg frame5.jpg
```

Ожидается `200 None` и пять строк в порядке убывания `score`. На моём прогоне победил `frame1.jpg` (94.9: резкость 94, улыбка, глаза открыты), последним оказался `frame2.jpg` (31.1: взгляд вниз, глаза закрыты). Ваши числа могут отличаться на пару пунктов из-за другого ресайза.

Рисунок 3: результат.

![Рейтинг пяти кадров](shots/t02_main.png)

Рисунок 4: те же кадры в порядке рейтинга.

![Кадры по рейтингу](shots/frames_ranked.png)

## Часть 5. Что будет, если

Для 5.3 и 5.4 нужны Pillow и numpy: `pip3 install --user pillow numpy`.

**5.1. PDF вместо JPG.** Подставим файл `frame1.pdf`.

```bash
printf '%%PDF-1.4\n1 0 obj<</Type/Catalog>>endobj\ntrailer<</Root 1 0 R>>\n%%%%EOF\n' > frame1.pdf
./invoke.sh frame1.jpg frame1.pdf frame3.jpg
```

Rekognition смотрит на байты, а не на имя файла: достаточно, что внутри не JPEG и не PNG. Если просто переименовать JPEG в `.pdf`, ошибки не будет.

Ожидается: статус `200`, два кадра в рейтинге, а у PDF строка `InvalidImageFormatException`. Ошибка пойманная: одна плохая картинка не роняет всю серию.

**5.2. Кадр без лица.**

```bash
./invoke.sh frame1.jpg noface.jpg frame3.jpg
```

Ожидается: `noface.jpg  skipped: no face`. Это не ошибка. `DetectFaces` вернул пустой `FaceDetails`, и функция просто пропустила кадр.

**5.3. Размытый кадр теряет баллы.**

```bash
python3 -c "
from PIL import Image, ImageFilter
Image.open('frame1.jpg').filter(ImageFilter.GaussianBlur(6)).save('frame1_blur.jpg', quality=85)"
./invoke.sh frame1.jpg frame1_blur.jpg
```

Ожидается: у размытой копии `sharp` около 2 против 94 у оригинала, итог около 56 против 95. Так видно, что оценка реагирует именно на резкость.

**5.4. Запрос больше лимита Lambda.** Сделаем два шумовых JPEG: 4,1 МБ и 4,7 МБ.

```bash
python3 - <<'P'
import io, os
from PIL import Image
import numpy as np
a = Image.fromarray((np.random.default_rng(1).random((2000, 2000, 3)) * 255).astype("uint8"))
for target, name in ((4.2e6, "big42.jpg"), (4.7e6, "big47.jpg")):
    lo, hi = 30, 98
    while hi - lo > 1:
        q = (lo + hi) // 2; b = io.BytesIO(); a.save(b, "JPEG", quality=q)
        if len(b.getvalue()) > target: hi = q
        else: lo = q
    a.save(name, quality=lo); print(name, round(os.path.getsize(name) / 1e6, 2), "MB")
P
./invoke.sh frame1.jpg big42.jpg
./invoke.sh frame1.jpg big47.jpg
```

Ожидается: первый вызов проходит (payload 5,6 МБ, `big42.jpg` без лиц, пропущен), второй падает до Lambda с `RequestEntityTooLargeException: Request must be smaller than 6291456 bytes`. Base64 раздувает файл примерно на треть, поэтому при лимите запроса 6 МБ на кадры остаётся около 4,5 МБ, то есть меньше, чем 5 МБ лимит Rekognition на байты.

Рисунок 5: проверки 5.1-5.4.

![PDF](shots/t03_pdf.png)

![Без лица](shots/t04_noface.png)

![Размытый кадр](shots/t05_blur.png)

![Лимит payload](shots/t06_limits.png)

**5.5. Нет прав.** Отключите политику у роли.

```bash
aws iam detach-role-policy --role-name ind-cover-pick-role --policy-arn arn:aws:iam::$ACC:policy/ind-cover-pick-detectfaces
./invoke.sh frame1.jpg frame3.jpg
```

Сразу после отключения ответ **не изменится**: права ещё действуют. У меня `AccessDeniedException` появился примерно на 241-й секунде. Повторяйте вызов раз в 15-20 секунд, пока не увидите ошибку.

```bash
for i in $(seq 1 20); do sleep 15; ./invoke.sh frame1.jpg frame3.jpg | grep -q AccessDenied && { echo denied; break; }; done
./invoke.sh frame1.jpg frame3.jpg
```

Ожидается: `AccessDeniedException: User: arn:aws:sts::...:assumed-role/ind-cover-pick-role/ind-cover-pick is not authorized to perform: rekognition:DetectFaces`. Функция при этом завершилась успешно (`200 None`): ошибка лежит внутри ответа, потому что `ClientError` пойман в коде.

Верните политику:

```bash
aws iam attach-role-policy --role-name ind-cover-pick-role --policy-arn arn:aws:iam::$ACC:policy/ind-cover-pick-detectfaces
./invoke.sh frame1.jpg frame3.jpg
```

Подключение работает быстро (у меня сработало за 13 секунд).

Рисунок 6: отказ.

![AccessDenied](shots/t07_denied.png)

Рисунок 7: лог вызова в CloudWatch Logs.
![Журнал ind-cover-pick в CloudWatch: START, END, REPORT по каждому вызову](shots/c04_cloudwatch_log.png)

## Проверка результата

- [ ] `aws lambda get-function --function-name ind-cover-pick --query 'Tags'` показывает `Lab=individual`.
- [ ] `aws iam list-attached-role-policies --role-name ind-cover-pick-role` показывает только две политики, S3 нет.
- [ ] Вызов на пяти кадрах возвращает `best` и пять строк рейтинга.
- [ ] Для PDF в `errors` стоит `InvalidImageFormatException`, для `noface.jpg` в `skipped` стоит `no face`.
- [ ] После отключения политики в ответе `AccessDeniedException`.

Рисунок 8: проверка ресурсов.

![Проверка ресурсов](shots/t01_verify.png)

## Удаление ресурсов

Нужно удалить по шагам: Tag Editor не видит роли, политики и группу логов.

```bash
aws lambda delete-function --function-name ind-cover-pick
aws logs delete-log-group --log-group-name /aws/lambda/ind-cover-pick
aws iam detach-role-policy --role-name ind-cover-pick-role --policy-arn arn:aws:iam::$ACC:policy/ind-cover-pick-detectfaces
aws iam detach-role-policy --role-name ind-cover-pick-role --policy-arn arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole
aws iam delete-role --role-name ind-cover-pick-role
aws iam delete-policy --policy-arn arn:aws:iam::$ACC:policy/ind-cover-pick-detectfaces
rm -rf ~/cover
```

Проверка: `aws lambda list-functions --query 'Functions[].FunctionName'` не содержит `ind-cover-pick`, `aws iam get-role --role-name ind-cover-pick-role` отвечает `NoSuchEntity`. Лог-группа: `aws logs describe-log-groups --log-group-name-prefix /aws/lambda/ind-` возвращает пустой список. Расходы проверьте в Billing через сутки.

## Источники кадров

Все кадры: NASA, Public domain. Страницы файлов на Wikimedia Commons, лицензия проверена на странице файла.

| Кадр | Файл на Commons | Лицензия |
|---|---|---|
| frame1 | [S07-02-007 (STS-007, Ride on aft flight deck)](https://commons.wikimedia.org/wiki/File:S07-02-007_-_STS-007_-_Mission_Specialist_(MS)_Ride_on_aft_flight_deck_-_DPLA_-_afdb730fcf3edd3517094609e507e141.jpg) | Public domain |
| frame2 | [S07-02-031 (STS-007, Ride on aft flight deck)](https://commons.wikimedia.org/wiki/File:S07-02-031_-_STS-007_-_Mission_Specialist_(MS)_Ride_on_aft_flight_deck_-_DPLA_-_81b5e65484920e048f1da80d496237c2.jpg) | Public domain |
| frame3 | [STS-7, Sally Ride (s07-31-1603)](https://commons.wikimedia.org/wiki/File:STS-7_-_Sally_Ride,_first_American_woman_in_space,_during_STS-7_mission_(s07-31-1603).jpg) | Public domain |
| frame4 | [Dr. Sally Ride in Space Shuttle cockpit ... HP-41C](https://commons.wikimedia.org/wiki/File:Dr._Sally_Ride_in_Space_Shuttle_cockpit_on_mission_STS-7_(1983)_with_three_levitating_calculators_HP-41C.jpg) | Public domain |
| frame5 | [Ride on the Flight Deck, GPN-2000-001083](https://commons.wikimedia.org/wiki/File:Ride_on_the_Flight_Deck_-_GPN-2000-001083.jpg) | Public domain |
| noface | [S07-14-607 (STS-007, CFES experiment)](https://commons.wikimedia.org/wiki/File:S07-14-607_-_STS-007_-_Mission_Specialist_(MS)_Ride_conducts_CFES_experiment_on_middeck_-_DPLA_-_a792f817182427bac93e452ec797e085.jpg) | Public domain |

[^1]: Amazon Web Services (2026). _Detecting faces in an image_. Amazon Rekognition Developer Guide. Available at: https://docs.aws.amazon.com/rekognition/latest/dg/faces-detect-images.html
[^2]: Amazon Web Services (2026). _invoke_. AWS CLI Command Reference, lambda. Available at: https://docs.aws.amazon.com/cli/latest/reference/lambda/invoke.html
