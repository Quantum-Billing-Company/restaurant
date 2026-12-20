import 'app_state.dart';
import 'db.dart';
import 'models.dart';

/// A restaurant's usual menu, in the app's language: starters, grills,
/// main dishes, sandwiches, desserts, cold and hot drinks, and a few
/// tables. Prices are a starting point for a restaurant in Saudi riyals.
Future<void> addSampleMenu({bool tables = true}) async {
  final ar = app.rtl;
  String s(String en, String a) => ar ? a : en;
  final starters = s('Starters', 'المقبلات');
  final grills = s('Grills', 'المشويات');
  final mains = s('Main dishes', 'الأطباق الرئيسية');
  final sandwiches = s('Sandwiches', 'الساندويتشات');
  final desserts = s('Desserts', 'الحلويات');
  final cold = s('Cold drinks', 'المشروبات الباردة');
  final hot = s('Hot drinks', 'المشروبات الساخنة');
  // (name, description, category, price, station)
  final menu = [
    (s('Hummus', 'حمص'), s('With olive oil and warm bread', 'بزيت الزيتون والخبز الساخن'), starters, 14.0, 'kitchen'),
    (s('Moutabal', 'متبل'), s('Smoked aubergine and tahini', 'باذنجان مشوي وطحينة'), starters, 15.0, 'kitchen'),
    (s('Fattoush', 'فتوش'), s('Fresh vegetables, crispy bread, pomegranate', 'خضار طازجة وخبز محمص ودبس رمان'), starters, 18.0, 'kitchen'),
    (s('Lentil soup', 'شوربة عدس'), s('With lemon and croutons', 'مع الليمون والخبز المحمص'), starters, 12.0, 'kitchen'),
    (s('Mixed grill', 'مشاوي مشكلة'), s('Kebab, shish tawook and lamb chops', 'كباب وشيش طاووق وريش'), grills, 79.0, 'kitchen'),
    (s('Shish tawook', 'شيش طاووق'), s('Marinated chicken, garlic sauce', 'دجاج متبل مع الثومية'), grills, 39.0, 'kitchen'),
    (s('Lamb kebab', 'كباب لحم'), s('Charcoal grilled, with grilled tomato', 'على الفحم مع الطماط المشوي'), grills, 45.0, 'kitchen'),
    (s('Lamb chops', 'ريش غنم'), s('Six pieces', 'ست قطع'), grills, 69.0, 'kitchen'),
    (s('Chicken kabsa', 'كبسة دجاج'), s('Half chicken on spiced rice', 'نصف دجاج على الرز البخاري'), mains, 35.0, 'kitchen'),
    (s('Lamb mandi', 'مندي لحم'), s('Slow cooked lamb, mandi rice', 'لحم مطهو ببطء مع رز المندي'), mains, 65.0, 'kitchen'),
    (s('Grilled fish', 'سمك مشوي'), s('Catch of the day with rice', 'سمك اليوم مع الرز'), mains, 58.0, 'kitchen'),
    (s('Beef burger', 'برجر لحم'), s('With fries', 'مع البطاطس'), sandwiches, 32.0, 'kitchen'),
    (s('Chicken shawarma', 'شاورما دجاج'), s('With pickles and garlic', 'مع المخلل والثومية'), sandwiches, 16.0, 'kitchen'),
    (s('Falafel wrap', 'لفافة فلافل'), s('Tahini and fresh vegetables', 'طحينة وخضار طازجة'), sandwiches, 12.0, 'kitchen'),
    (s('French fries', 'بطاطس مقلية'), '', sandwiches, 10.0, 'kitchen'),
    (s('Kunafa', 'كنافة'), s('With cheese, hot', 'بالجبن، ساخنة'), desserts, 25.0, 'counter'),
    (s('Umm Ali', 'أم علي'), '', desserts, 22.0, 'counter'),
    (s('Ice cream', 'آيس كريم'), s('Three scoops', 'ثلاث كرات'), desserts, 15.0, 'counter'),
    (s('Fresh orange juice', 'عصير برتقال طازج'), '', cold, 14.0, 'counter'),
    (s('Lemon mint', 'ليمون بالنعناع'), '', cold, 14.0, 'counter'),
    (s('Soft drink', 'مشروب غازي'), '', cold, 6.0, 'none'),
    (s('Water', 'مياه'), '', cold, 3.0, 'none'),
    (s('Arabic coffee', 'قهوة عربية'), s('With dates', 'مع التمر'), hot, 10.0, 'counter'),
    (s('Karak tea', 'شاي كرك'), '', hot, 8.0, 'counter'),
    (s('Cappuccino', 'كابتشينو'), '', hot, 16.0, 'counter'),
  ];
  for (final m in menu) {
    await Db.saveProduct(Product(
      name: m.$1,
      description: m.$2.isEmpty ? null : m.$2,
      category: m.$3,
      price: m.$4,
      cost: (m.$4 * 0.32).roundToDouble(),
      station: m.$5,
      // Bottles are counted: the stock goes down with each one sold.
      trackStock: m.$5 == 'none',
      stock: m.$5 == 'none' ? 48 : 0,
      lowStock: m.$5 == 'none' ? 12 : 0,
      unit: m.$5 == 'none' ? s('bottle', 'عبوة') : null,
    ));
  }
  if (tables && (await Db.tables()).isEmpty) {
    for (var i = 1; i <= 12; i++) {
      await Db.saveTable(DiningTable(
        name: s('Table $i', 'طاولة $i'),
        area: i <= 8 ? s('Indoor', 'الصالة') : s('Terrace', 'الجلسات الخارجية'),
        seats: i % 3 == 0 ? 6 : (i % 2 == 0 ? 4 : 2),
      ));
    }
  }
  await Db.saveParty(Party(kind: 'S', name: s('Fresh produce co. (sample)', 'شركة الخضار الطازجة (مثال)')));
}
