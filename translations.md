# Localization specification

Exactly three initial locales are English `en`, French `fr` and Arabic `ar`. Before sign-in, use the supported device UI language if available, otherwise English, and offer a language selector. Onboarding asks each account to confirm its language before activation. Save the preference on the server and restore it on launch and new devices. Apply a selection immediately with a saving state and restore the last saved preference on failure. Only the committed account language drives push.

## Static and dynamic text
- Flutter localization resources (e.g. ARB/ICU messages) for navigation, forms, validation, status, error/success messages, auth, admin, calendar and histories. Use locale-aware grammar and formatting.
- Dynamic category/type/instance names stored in DB with unique language rows. Admin must supply all three nonblank translations before publication. No hardcoded or English-only dynamic labels.
- Notification renderer uses latest saved recipient locale at dispatch and latest published names. Use general localized templates compatible with arbitrary document names; avoid grammatical gender assumptions for user-defined labels.
- If a required published name is missing, record a safe configuration error and suppress the affected push. Re-evaluate on the same day after a fix if still eligible. Show a localized unavailable state for affected UI text. Other deadlines keep working.
- Arabic RTL layout, direction-aware icons, font coverage, mixed Arabic/Latin dates, correct plural categories (zero/one/two/few/many/other as relevant), screen-reader labels. Verify actual phone UI.

The Flutter app's common and account strings are in `app/lib/l10n/`. The regular catalog reads all three names in one authorized snapshot, so switching locale can redraw the same records immediately. It uses a localized unavailable label for an absent name. The administrator can edit the starter definitions, assign them to accounts and provide custom names for separate instances such as Car 1 and Car 2. The migration supplies templates and types. Assignments and instances are set up by the administrator for real accounts.

## Example editable seed translations
| English | French | Arabic |
|---|---|---|
| Car 1 | Voiture 1 | السيارة 1 |
| Car 2 | Voiture 2 | السيارة 2 |
| Vehicle registration | Carte grise | البطاقة الرمادية |
| Vehicle insurance | Assurance automobile | التأمين على السيارة |
| Technical inspection | Visite technique | الفحص التقني |
| Driving licence | Permis de conduire | رخصة السياقة |
| Annual vehicle tax | Vignette automobile | الضريبة السنوية على السيارات |
| House 1 | Maison 1 | المنزل 1 |
| House 2 | Maison 2 | المنزل 2 |
| Internet subscription | Abonnement Internet | اشتراك الإنترنت |
| Water bill | Facture d’eau | فاتورة الماء |
| Electricity bill | Facture d’électricité | فاتورة الكهرباء |
| Home insurance | Assurance habitation | التأمين على المنزل |
| Rent | Loyer | الإيجار |
| University | Université | الجامعة |
| Semester 1 tuition | Frais du semestre 1 | رسوم الفصل الدراسي الأول |
| Semester 2 tuition | Frais du semestre 2 | رسوم الفصل الدراسي الثاني |
| Registration fees | Frais d’inscription | رسوم التسجيل |
| Scholarship deadline | Date limite de bourse | آخر أجل للمنحة الدراسية |
| Personal documents | Documents personnels | الوثائق الشخصية |
| National ID | Carte nationale d’identité | البطاقة الوطنية للتعريف |
| Passport | Passeport | جواز السفر |

These are starter strings, subject to owner linguistic review and editable from the admin panel.

## Example notification body templates (insurance)
| Remaining | English | French | Arabic |
|---|---|---|---|
| 3 days | Your vehicle insurance expires in 3 days. | Votre assurance automobile expire dans 3 jours. | ستنتهي صلاحية التأمين على سيارتك بعد 3 أيام. |
| 2 days | Your vehicle insurance expires in 2 days. | Votre assurance automobile expire dans 2 jours. | ستنتهي صلاحية التأمين على سيارتك بعد يومين. |
| 1 day | Your vehicle insurance expires tomorrow. | Votre assurance automobile expire demain. | ستنتهي صلاحية التأمين على سيارتك غدًا. |
| 0 days | Your vehicle insurance expires today. | Votre assurance automobile expire aujourd’hui. | ستنتهي صلاحية التأمين على سيارتك اليوم. |
| Expired | Your vehicle insurance has expired. | Votre assurance automobile a expiré. | انتهت صلاحية التأمين على سيارتك. |

Use generalized templates with separate labels for names, remaining days and the date to avoid gender agreement assumptions about editable labels. Prefer native Unicode direction isolation for mixed Arabic and Latin content. Flutter static strings and server notification templates have separate runtimes and share locale fixtures. Test tomorrow/today and Arabic counts 2, 3, 11 and 100. Saved language changes affect future sends, and recorded history displays the content actually submitted. [Flutter localization](https://docs.flutter.dev/ui/internationalization)
