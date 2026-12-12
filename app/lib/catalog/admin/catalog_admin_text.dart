import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'catalog_admin_data.dart';

enum CatalogText {
  categories('Categories', 'Catégories', 'الفئات'),
  emptyCategories(
    'No categories yet.',
    'Aucune catégorie.',
    'لا توجد فئات بعد.',
  ),
  newCategory('New category', 'Nouvelle catégorie', 'فئة جديدة'),
  types('Deadline types', 'Types d’échéance', 'أنواع المواعيد النهائية'),
  emptyTypes(
    'No deadline types yet.',
    'Aucun type d’échéance.',
    'لا توجد أنواع مواعيد بعد.',
  ),
  newType('New deadline type', 'Nouveau type d’échéance', 'نوع موعد جديد'),
  assignments('Assignments', 'Attributions', 'التعيينات'),
  noAssignments(
    'No accounts assigned.',
    'Aucun compte attribué.',
    'لم تُعيَّن أي حسابات.',
  ),
  manageAssignments(
    'Manage assignments',
    'Gérer les attributions',
    'إدارة التعيينات',
  ),
  assign('Assign', 'Attribuer', 'تعيين'),
  revoke('Revoke', 'Retirer', 'إلغاء التعيين'),
  selectedAccounts(
    'Selected accounts',
    'Comptes sélectionnés',
    'الحسابات المحددة',
  ),
  allEligibleAccounts(
    'All eligible accounts',
    'Tous les comptes admissibles',
    'جميع الحسابات المؤهلة',
  ),
  findAccounts(
    'Find accounts by name or email',
    'Rechercher par nom ou e-mail',
    'ابحث بالاسم أو البريد الإلكتروني',
  ),
  noMatchingAccounts(
    'No eligible accounts found.',
    'Aucun compte admissible trouvé.',
    'لم يُعثر على حسابات مؤهلة.',
  ),
  clearSelection('Clear selection', 'Effacer la sélection', 'مسح التحديد'),
  instances('Instances', 'Instances', 'النسخ'),
  emptyInstances('No instances yet.', 'Aucune instance.', 'لا توجد نسخ بعد.'),
  newInstance('New instance', 'Nouvelle instance', 'نسخة جديدة'),
  inheritNames(
    'Use category names',
    'Utiliser les noms de la catégorie',
    'استخدام أسماء الفئة',
  ),
  edit('Edit', 'Modifier', 'تعديل'),
  editCategory('Edit category', 'Modifier la catégorie', 'تعديل الفئة'),
  editType(
    'Edit deadline type',
    'Modifier le type d’échéance',
    'تعديل نوع الموعد',
  ),
  editInstance('Edit instance', 'Modifier l’instance', 'تعديل النسخة'),
  englishName('English name', 'Nom en anglais', 'الاسم بالإنجليزية'),
  frenchName('French name', 'Nom en français', 'الاسم بالفرنسية'),
  arabicName('Arabic name', 'Nom en arabe', 'الاسم بالعربية'),
  order('Display order', 'Ordre d’affichage', 'ترتيب العرض'),
  icon('Icon', 'Icône', 'الأيقونة'),
  publication('Publication', 'Publication', 'النشر'),
  draft('Draft', 'Brouillon', 'مسودة'),
  published('Published', 'Publié', 'منشور'),
  archived('Archived', 'Archivé', 'مؤرشف'),
  active('Active', 'Actif', 'نشط'),
  inactive('Inactive', 'Inactif', 'غير نشط'),
  preview('Preview', 'Aperçu', 'معاينة'),
  confirm('Confirm', 'Confirmer', 'تأكيد'),
  cancel('Cancel', 'Annuler', 'إلغاء'),
  save('Save', 'Enregistrer', 'حفظ'),
  retry('Retry', 'Réessayer', 'إعادة المحاولة'),
  refresh('Refresh', 'Actualiser', 'تحديث'),
  move('Move type', 'Déplacer le type', 'نقل النوع'),
  targetCategory(
    'Destination category',
    'Catégorie de destination',
    'الفئة الوجهة',
  ),
  destinationInstance(
    'Destination instance',
    'Instance de destination',
    'النسخة الوجهة',
  ),
  noDestinations(
    'Create the destination category first.',
    'Créez d’abord la catégorie de destination.',
    'أنشئ الفئة الوجهة أولاً.',
  ),
  missingDestination(
    'Create an eligible destination instance for this account.',
    'Créez une instance de destination admissible pour ce compte.',
    'أنشئ نسخة وجهة مؤهلة لهذا الحساب.',
  ),
  delete('Permanently remove', 'Supprimer définitivement', 'إزالة نهائية'),
  deleteNotice(
    'Remove this archived item permanently? The server checks for dependent records.',
    'Supprimer définitivement cet élément archivé ? Le serveur vérifie les données liées.',
    'هل تريد إزالة هذا العنصر المؤرشف نهائيًا؟ يتحقق الخادم من السجلات المرتبطة.',
  ),
  archiveNotice(
    'Archive this item and hide it from affected users?',
    'Archiver cet élément et le masquer aux utilisateurs concernés ?',
    'هل تريد أرشفة هذا العنصر وإخفاءه عن المستخدمين المعنيين؟',
  ),
  unpublishNotice(
    'Return this item to draft and hide it from affected users?',
    'Replacer cet élément en brouillon et le masquer aux utilisateurs concernés ?',
    'هل تريد إعادة هذا العنصر إلى المسودة وإخفاءه عن المستخدمين المعنيين؟',
  ),
  inaccessible(
    'The current session cannot manage this catalog.',
    'La session actuelle ne peut pas gérer ce catalogue.',
    'لا يمكن للجلسة الحالية إدارة هذا الدليل.',
  ),
  invalid(
    'The catalog changed or the selection is invalid. Refresh and try again.',
    'Le catalogue a changé ou la sélection est invalide. Actualisez puis réessayez.',
    'تغيّر الدليل أو أن التحديد غير صالح. حدّث البيانات ثم أعد المحاولة.',
  ),
  dependencies(
    'This item still has dependent records.',
    'Des données dépendent encore de cet élément.',
    'لا تزال هناك سجلات مرتبطة بهذا العنصر.',
  ),
  requestFailed(
    'The operation could not be completed. Try again.',
    'L’opération n’a pas pu aboutir. Réessayez.',
    'تعذّر إتمام العملية. أعد المحاولة.',
  ),
  unavailable('Name unavailable', 'Nom indisponible', 'الاسم غير متاح'),
  requiredName('Enter a name.', 'Saisissez un nom.', 'أدخل اسمًا.'),
  enterInteger(
    'Enter a valid whole number.',
    'Saisissez un nombre entier valide.',
    'أدخل عددًا صحيحًا صالحًا.',
  ),
  globalRule(
    'Default reminder rule',
    'Règle de rappel par défaut',
    'قاعدة التذكير الافتراضية',
  ),
  globalRuleNotice(
    'Applies to every category and deadline type without its own rule.',
    'S’applique à chaque catégorie et type d’échéance sans règle propre.',
    'تنطبق على كل فئة ونوع موعد ليست له قاعدة خاصة.',
  ),
  overrideRule(
    'Reminder rule override',
    'Règle de rappel spécifique',
    'قاعدة تذكير مخصصة',
  ),
  inheritedRule(
    'Following the inherited rule',
    'Règle héritée appliquée',
    'تُطبَّق القاعدة الموروثة',
  ),
  removeOverride(
    'Use inherited rule',
    'Utiliser la règle héritée',
    'استخدام القاعدة الموروثة',
  ),
  removeOverrideNotice(
    'Use the inherited reminder rule for this item?',
    'Utiliser la règle de rappel héritée pour cet élément ?',
    'هل تريد استخدام قاعدة التذكير الموروثة لهذا العنصر؟',
  ),
  leadDays(
    'Days before expiry',
    'Jours avant l’expiration',
    'الأيام قبل الانتهاء',
  ),
  reminderTime(
    'Reminder time in Morocco',
    'Heure du rappel au Maroc',
    'وقت التذكير في المغرب',
  ),
  daily('Repeat daily', 'Répéter chaque jour', 'التكرار يوميًا'),
  overdue(
    'Days after expiry',
    'Jours après l’expiration',
    'الأيام بعد الانتهاء',
  ),
  highPriority('High priority', 'Priorité élevée', 'أولوية عالية'),
  chooseOverdueDays(
    'Enter a number from 0 to 7.',
    'Saisissez un nombre de 0 à 7.',
    'أدخل عددًا من ٠ إلى ٧.',
  ),
  car('Car', 'Voiture', 'سيارة'),
  home('House', 'Maison', 'منزل'),
  school('University', 'Université', 'جامعة'),
  documents('Documents', 'Documents', 'وثائق'),
  identity('Identity', 'Identité', 'هوية'),
  insurance('Insurance', 'Assurance', 'تأمين'),
  tools('Tools', 'Outils', 'أدوات'),
  payments('Payments', 'Paiements', 'مدفوعات'),
  internet('Internet', 'Internet', 'الإنترنت'),
  water('Water', 'Eau', 'ماء'),
  electricity('Electricity', 'Électricité', 'كهرباء'),
  calendar('Calendar', 'Calendrier', 'تقويم'),
  other('Other', 'Autre', 'أخرى');

  const CatalogText(this.en, this.fr, this.ar);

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

extension ManagedCatalogPresentation on ManagedCatalogItem {
  String title(BuildContext context, {ManagedCatalogItem? parent}) {
    final source = kind == ManagedCatalogKind.instance && !customName
        ? parent?.names
        : names;
    return source?[Localizations.localeOf(context).languageCode] ??
        CatalogText.unavailable.of(context);
  }

  String statusLabel(BuildContext context) => switch (kind) {
    ManagedCatalogKind.instance =>
      (publication == CatalogPublication.published
              ? CatalogText.active
              : CatalogText.inactive)
          .of(context),
    _ => publication.label(context),
  };
}

extension CatalogPublicationPresentation on CatalogPublication {
  String label(BuildContext context) => switch (this) {
    CatalogPublication.draft => CatalogText.draft.of(context),
    CatalogPublication.published => CatalogText.published.of(context),
    CatalogPublication.archived => CatalogText.archived.of(context),
  };
}

String catalogOperationError(BuildContext context, Object error) {
  final code = error is PostgrestException ? error.code : null;
  return switch (code) {
    '42501' || 'PGRST301' || 'PGRST303' => CatalogText.inaccessible.of(context),
    '23503' => CatalogText.dependencies.of(context),
    '22023' || 'P0002' || '23505' => CatalogText.invalid.of(context),
    _ => CatalogText.requestFailed.of(context),
  };
}

String catalogCount(BuildContext context, int count, {required bool accounts}) {
  final number = MaterialLocalizations.of(context).formatDecimal(count);
  return switch (Localizations.localeOf(context).languageCode) {
    'fr' =>
      accounts
          ? 'Comptes concernés : $number'
          : 'Échéances concernées : $number',
    'ar' =>
      accounts
          ? 'عدد الحسابات المعنية: $number'
          : 'عدد المواعيد المعنية: $number',
    _ =>
      accounts ? 'Affected accounts: $number' : 'Affected deadlines: $number',
  };
}

String catalogIconLabel(BuildContext context, String? key) => switch (key) {
  'car' => CatalogText.car,
  'home' => CatalogText.home,
  'school' => CatalogText.school,
  'documents' => CatalogText.documents,
  'id' => CatalogText.identity,
  'insurance' => CatalogText.insurance,
  'tools' => CatalogText.tools,
  'payments' => CatalogText.payments,
  'internet' => CatalogText.internet,
  'water' => CatalogText.water,
  'electricity' => CatalogText.electricity,
  'calendar' => CatalogText.calendar,
  _ => CatalogText.other,
}.of(context);
