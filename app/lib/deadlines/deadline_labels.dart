import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';
import 'deadline_models.dart';

enum DeadlineDetailLabel {
  details('Deadline details', 'Détails de l’échéance', 'تفاصيل الموعد'),
  startDate(
    'Start date in Smart Deadline',
    'Date de début dans Smart Deadline',
    'تاريخ البدء في التطبيق',
  ),
  endDate('End date', 'Date d’échéance', 'تاريخ الانتهاء'),
  noDate('No date set', 'Aucune date définie', 'لم يُحدد تاريخ'),
  renew('Renew', 'Renouveler', 'تجديد'),
  setDeadline('Set deadline', 'Définir l’échéance', 'تحديد الموعد'),
  newDates('New dates', 'Nouvelles dates', 'التواريخ الجديدة'),
  previousDates('Previous dates', 'Dates précédentes', 'التواريخ السابقة'),
  newStartPreview(
    'New start date (preview)',
    'Nouvelle date de début (aperçu)',
    'تاريخ البدء الجديد (معاينة)',
  ),
  newEndDate(
    'New end date',
    'Nouvelle date d’échéance',
    'تاريخ الانتهاء الجديد',
  ),
  chooseEndDate(
    'Choose an end date',
    'Choisir une date d’échéance',
    'اختيار تاريخ الانتهاء',
  ),
  save('Save', 'Enregistrer', 'حفظ'),
  saved('Deadline saved.', 'Échéance enregistrée.', 'حُفظ الموعد.'),
  dateUnchanged(
    'The end date is unchanged.',
    'La date d’échéance est inchangée.',
    'لم يتغير تاريخ الانتهاء.',
  ),
  dateConflict(
    'The deadline changed. Reload it before saving.',
    'L’échéance a été modifiée. Actualisez-la avant d’enregistrer.',
    'تغيّر الموعد. حدّث البيانات قبل الحفظ.',
  ),
  dateRejected(
    'Choose an end date on or after today in Morocco.',
    'Choisissez une date à partir d’aujourd’hui au Maroc.',
    'اختر تاريخ انتهاء يوافق اليوم في المغرب أو يأتي بعده.',
  ),
  writeUnconfirmed(
    'Could not confirm the save. Reload to check the saved values.',
    'L’enregistrement n’a pas pu être confirmé. Actualisez pour vérifier les valeurs enregistrées.',
    'تعذّر تأكيد الحفظ. حدّث البيانات للتحقق من القيم المحفوظة.',
  ),
  reload('Reload', 'Actualiser', 'تحديث'),
  reloadFailed(
    'Could not reload this deadline.',
    'Impossible d’actualiser cette échéance.',
    'تعذّر تحديث هذا الموعد.',
  ),
  deadlineUnavailable(
    'This deadline is unavailable.',
    'Cette échéance est indisponible.',
    'هذا الموعد غير متاح.',
  ),
  notes('Notes', 'Notes', 'ملاحظات'),
  amount('Amount', 'Montant', 'المبلغ'),
  amountMad('Amount (MAD)', 'Montant (MAD)', 'المبلغ (درهم مغربي)'),
  editDetails(
    'Edit notes and amount',
    'Modifier les notes et le montant',
    'تعديل الملاحظات والمبلغ',
  ),
  metadataSaved('Details saved.', 'Détails enregistrés.', 'حُفظت التفاصيل.'),
  metadataReload(
    'Details saved. Reload to see the current values.',
    'Détails enregistrés. Actualisez pour voir les valeurs actuelles.',
    'حُفظت التفاصيل. حدّث البيانات لرؤية القيم الحالية.',
  ),
  detailsRejected(
    'Check the notes and amount, then try again.',
    'Vérifiez les notes et le montant, puis réessayez.',
    'تحقق من الملاحظات والمبلغ ثم حاول مرة أخرى.',
  ),
  amountInvalid(
    'Enter a nonnegative amount with up to two decimal places.',
    'Saisissez un montant positif ou nul, avec deux décimales au maximum.',
    'أدخل مبلغًا غير سالب بمنزلتين عشريتين على الأكثر.',
  ),
  notesTooLong(
    'Use 4,000 characters or fewer.',
    'Utilisez au maximum 4 000 caractères.',
    'استخدم ٤٠٠٠ حرف أو أقل.',
  ),
  history('Renewal history', 'Historique des renouvellements', 'سجل التجديدات'),
  historyEmpty(
    'There are no renewal records yet.',
    'Aucun renouvellement enregistré.',
    'لا توجد تجديدات مسجلة بعد.',
  ),
  historyUnavailable(
    'Could not load renewal history.',
    'Impossible de charger l’historique des renouvellements.',
    'تعذّر تحميل سجل التجديدات.',
  ),
  recordedAtUtc('Recorded at (UTC)', 'Enregistré à (UTC)', 'وقت التسجيل (UTC)'),
  accountOwner('Account owner', 'Titulaire du compte', 'صاحب الحساب'),
  unavailableActor(
    'Account unavailable',
    'Compte indisponible',
    'الحساب غير متاح',
  ),
  renewedBy('Renewed by', 'Renouvelé par', 'جدّده'),
  revision('Revision', 'Version', 'الإصدار'),
  savedDeadline('Saved deadline', 'Échéance enregistrée', 'موعد محفوظ'),
  loadMore('Load more', 'Afficher plus', 'عرض المزيد');

  const DeadlineDetailLabel(this.en, this.fr, this.ar);
  final String en;
  final String fr;
  final String ar;

  String of(BuildContext context) =>
      switch (Localizations.localeOf(context).languageCode) {
        'fr' => fr,
        'ar' => ar,
        _ => en,
      };
}

String formatDeadlineDate(BuildContext context, DateTime date) => DateFormat(
  'dd/MM/yyyy',
  Localizations.localeOf(context).languageCode,
).format(date);

String formatDeadlineAmount(BuildContext context, String amount) =>
    NumberFormat.currency(
      locale: Localizations.localeOf(context).languageCode,
      name: 'MAD',
      symbol: 'MAD',
      decimalDigits: 2,
    ).format(num.parse(amount));

String deadlineStatusLabel(AppLocalizations labels, DeadlineStatus status) =>
    switch (status) {
      DeadlineStatus.valid => labels.dashboardValid,
      DeadlineStatus.upcoming => labels.dashboardUpcoming,
      DeadlineStatus.urgent => labels.dashboardUrgent,
      DeadlineStatus.expired => labels.dashboardExpired,
      DeadlineStatus.unconfigured => labels.dashboardUnconfigured,
    };

Icon deadlineStatusIcon(
  BuildContext context,
  DeadlineStatus status, {
  double? size,
}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final (icon, color) = switch (status) {
    DeadlineStatus.valid => (
      Icons.check_circle_outline,
      dark ? const Color(0xff80d9a8) : const Color(0xff236c45),
    ),
    DeadlineStatus.upcoming => (
      Icons.schedule,
      dark ? const Color(0xffffbe85) : const Color(0xff9e4807),
    ),
    DeadlineStatus.urgent => (
      Icons.warning_amber_rounded,
      dark ? const Color(0xffffaaa4) : const Color(0xffba1a1a),
    ),
    DeadlineStatus.expired => (
      Icons.error_outline,
      dark ? const Color(0xffffbebc) : const Color(0xff830d25),
    ),
    DeadlineStatus.unconfigured => (
      Icons.remove_circle_outline,
      Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  };
  return Icon(icon, color: color, size: size);
}
