import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/app_config.dart';
import '../models/product.dart';

/// طبقة الاتصال الحقيقية المباشرة مع قاعدة بيانات Supabase (REST API)
/// أي تعديل في لوحة التحكم (منتج، قسم، كود خصم، حالة طلب) يظهر هنا مباشرةً.
class MaqwatiApiService {
  String get _rest => AppConfig.apiBaseUrl;
  Map<String, String> get _headers => AppConfig.supabaseHeaders;

  Future<List<Product>> fetchProducts() async {
    if (!AppConfig.isBackendConfigured) return [];
    final uri = Uri.parse(
      '$_rest/products?is_available=eq.true&order=created_at.desc',
    );
    final res = await http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) return [];
    final List data = jsonDecode(res.body) as List;
    return data.map((j) {
      final map = j as Map<String, dynamic>;
      return Product(
        id: map['id'].toString(),
        name: map['name']?.toString() ?? '',
        category: map['category']?.toString() ?? 'قات قطف اليوم',
        origin: map['origin']?.toString() ?? '',
        price: (map['price'] as num?)?.toDouble() ?? 0,
        badge: (map['stock'] as num?) != null && (map['stock'] as num) > 0
            ? 'متوفر الآن'
            : null,
        description: map['description']?.toString() ?? '',
        rating: 5.0,
        reviewsCount: (map['sales_count'] as num?)?.toInt() ?? 0,
        freshnessLabel: 'قطف اليوم',
        accentShade: 0,
      );
    }).toList();
  }

  Future<List<String>> fetchCategories() async {
    if (!AppConfig.isBackendConfigured) return AppConfig.defaultCategories;
    final uri = Uri.parse(
      '$_rest/categories?is_active=eq.true&order=sort_order.asc',
    );
    final res = await http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return AppConfig.defaultCategories;
    final List data = jsonDecode(res.body) as List;
    final names = data
        .map((e) => (e as Map<String, dynamic>)['name']?.toString() ?? '')
        .where((s) => s.isNotEmpty)
        .toList();
    return ['الكل', ...names];
  }

  Future<Map<String, dynamic>?> fetchAppSettings() async {
    if (!AppConfig.isBackendConfigured) return null;
    final uri = Uri.parse('$_rest/app_settings?id=eq.1&limit=1');
    final res = await http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return null;
    final List data = jsonDecode(res.body) as List;
    if (data.isEmpty) return null;
    return data.first as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>?> submitOrder(Map<String, dynamic> payload) async {
    if (!AppConfig.isBackendConfigured) return null;
    final orderNumber = payload['order_number']?.toString() ??
        '#MQ${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';
    final body = {
      'order_number': orderNumber,
      'customer_name': payload['customer_name'] ?? 'عميل مقوتي',
      'customer_phone': payload['customer_phone'] ?? '',
      'city': payload['city'] ?? 'عدن',
      'address_details': payload['address_details'] ?? '',
      'items_summary': payload['items_summary'] ?? '',
      'items_json': payload['items_json'] ?? [],
      'subtotal': payload['subtotal'] ?? 0,
      'discount': payload['discount'] ?? 0,
      'delivery_fee': payload['delivery_fee'] ?? 0,
      'total': payload['total'] ?? 0,
      'coupon_code': payload['coupon_code'],
      'payment_method': payload['payment_method'] ?? 'عند الاستلام',
      'status': 'قيد الانتظار',
      'driver_name': 'لم يُعيّن بعد',
    };
    final uri = Uri.parse('$_rest/orders');
    final res = await http
        .post(uri, headers: _headers, body: jsonEncode(body))
        .timeout(const Duration(seconds: 15));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final decoded = jsonDecode(res.body);
      if (decoded is List && decoded.isNotEmpty) {
        return decoded.first as Map<String, dynamic>;
      }
      return body;
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> fetchOrders({
    String? phone,
    List<String> orderNumbers = const [],
  }) async {
    if (!AppConfig.isBackendConfigured) return [];
    final cleanPhone = (phone ?? '').trim();
    String? query;
    if (cleanPhone.isNotEmpty) {
      query =
          'customer_phone=eq.${Uri.encodeQueryComponent(cleanPhone)}&order=created_at.desc';
    } else if (orderNumbers.isNotEmpty) {
      final inList =
          orderNumbers.map((o) => '"${o.replaceAll('"', '')}"').join(',');
      query =
          'order_number=in.(${Uri.encodeQueryComponent(inList)})&order=created_at.desc';
    } else {
      return [];
    }
    final uri = Uri.parse('$_rest/orders?$query');
    final res = await http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) return [];
    return (jsonDecode(res.body) as List).cast<Map<String, dynamic>>();
  }

  Future<List<Map<String, dynamic>>> fetchRegions() async {
    if (!AppConfig.isBackendConfigured) return [];
    final uri = Uri.parse('$_rest/regions?is_active=eq.true&order=city.asc');
    final res = await http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return [];
    return (jsonDecode(res.body) as List).cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>?> fetchCustomerByPhone(String phone) async {
    if (!AppConfig.isBackendConfigured || phone.trim().isEmpty) return null;
    final uri = Uri.parse(
      '$_rest/customers?phone=eq.${Uri.encodeQueryComponent(phone.trim())}&limit=1',
    );
    final res = await http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return null;
    final List data = jsonDecode(res.body) as List;
    if (data.isEmpty) return null;
    return data.first as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>?> upsertCustomer({
    required String phone,
    required String name,
    required String city,
  }) async {
    if (!AppConfig.isBackendConfigured || phone.trim().isEmpty) return null;
    final existing = await fetchCustomerByPhone(phone);
    if (existing != null) {
      if (name.trim().isNotEmpty &&
          name.trim() != 'عميل مقوتي' &&
          existing['name'] != name.trim()) {
        await http
            .patch(
              Uri.parse('$_rest/customers?id=eq.${existing['id']}'),
              headers: _headers,
              body: jsonEncode({'name': name.trim(), 'city': city}),
            )
            .timeout(const Duration(seconds: 10));
      }
      return existing;
    }
    final res = await http
        .post(
          Uri.parse('$_rest/customers'),
          headers: _headers,
          body: jsonEncode({
            'name': name.trim().isEmpty ? 'عميل مقوتي' : name.trim(),
            'phone': phone.trim(),
            'city': city,
            'orders_count': 0,
            'wallet_balance': 0,
            'loyalty_points': 0,
            'is_blocked': false,
          }),
        )
        .timeout(const Duration(seconds: 10));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final decoded = jsonDecode(res.body);
      if (decoded is List && decoded.isNotEmpty) {
        return decoded.first as Map<String, dynamic>;
      }
    }
    return null;
  }

  Future<bool> updateCustomerStats({
    required String phone,
    double? walletBalance,
    int? loyaltyPoints,
    int? ordersCount,
  }) async {
    if (!AppConfig.isBackendConfigured || phone.trim().isEmpty) return false;
    final body = <String, dynamic>{};
    if (walletBalance != null) body['wallet_balance'] = walletBalance;
    if (loyaltyPoints != null) body['loyalty_points'] = loyaltyPoints;
    if (ordersCount != null) body['orders_count'] = ordersCount;
    if (body.isEmpty) return false;
    final uri = Uri.parse(
      '$_rest/customers?phone=eq.${Uri.encodeQueryComponent(phone.trim())}',
    );
    final res = await http
        .patch(uri, headers: _headers, body: jsonEncode(body))
        .timeout(const Duration(seconds: 10));
    return res.statusCode >= 200 && res.statusCode < 300;
  }

  Future<bool> submitTopUpRequest({
    required String customerName,
    required String customerPhone,
    required String method,
    required double amount,
  }) async {
    if (!AppConfig.isBackendConfigured) return false;
    final uri = Uri.parse('$_rest/topup_requests');
    final res = await http
        .post(
          uri,
          headers: _headers,
          body: jsonEncode({
            'customer_name': customerName,
            'customer_phone': customerPhone,
            'method': method,
            'amount': amount,
            'status': 'معلق',
          }),
        )
        .timeout(const Duration(seconds: 12));
    return res.statusCode >= 200 && res.statusCode < 300;
  }

  Future<List<Map<String, dynamic>>> fetchTopUpRequests(String phone) async {
    if (!AppConfig.isBackendConfigured || phone.trim().isEmpty) return [];
    final uri = Uri.parse(
      '$_rest/topup_requests?customer_phone=eq.${Uri.encodeQueryComponent(phone.trim())}&order=created_at.desc',
    );
    final res = await http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return [];
    return (jsonDecode(res.body) as List).cast<Map<String, dynamic>>();
  }

  Future<List<Map<String, dynamic>>> fetchNotifications(String city) async {
    if (!AppConfig.isBackendConfigured) return [];
    final uri = Uri.parse('$_rest/push_logs?order=created_at.desc&limit=30');
    final res = await http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return [];
    final rows = (jsonDecode(res.body) as List).cast<Map<String, dynamic>>();
    return rows.where((r) {
      final target = r['target_city']?.toString() ?? 'جميع العملاء';
      return target == 'جميع العملاء' ||
          target == 'الكل' ||
          target.contains(city);
    }).toList();
  }

  Future<Map<String, dynamic>?> validateCoupon(
    String code,
    double subtotal,
  ) async {
    if (!AppConfig.isBackendConfigured) return null;
    final cleanCode = Uri.encodeQueryComponent(code.trim().toUpperCase());
    final uri = Uri.parse(
      '$_rest/coupons?code=eq.$cleanCode&is_active=eq.true&limit=1',
    );
    final res = await http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return null;
    final List data = jsonDecode(res.body) as List;
    if (data.isEmpty) return null;
    final coupon = data.first as Map<String, dynamic>;
    final used = (coupon['used_count'] as num?)?.toInt() ?? 0;
    final limit = (coupon['usage_limit'] as num?)?.toInt() ?? 100;
    if (used >= limit) return null;
    final percent = (coupon['discount_percent'] as num?)?.toDouble() ?? 0;
    final discountAmount = (subtotal * percent) / 100.0;
    return {
      'valid': true,
      'id': coupon['id'],
      'code': coupon['code'],
      'used_count': used,
      'discount_percent': percent.toInt(),
      'discount_amount': discountAmount,
    };
  }

  Future<void> incrementCouponUsage(String code) async {
    if (!AppConfig.isBackendConfigured || code.trim().isEmpty) return;
    final cleanCode = Uri.encodeQueryComponent(code.trim().toUpperCase());
    final res = await http
        .get(
          Uri.parse('$_rest/coupons?code=eq.$cleanCode&limit=1'),
          headers: _headers,
        )
        .timeout(const Duration(seconds: 8));
    if (res.statusCode != 200) return;
    final List data = jsonDecode(res.body) as List;
    if (data.isEmpty) return;
    final row = data.first as Map<String, dynamic>;
    final nextUsed = ((row['used_count'] as num?)?.toInt() ?? 0) + 1;
    await http
        .patch(
          Uri.parse('$_rest/coupons?id=eq.${row['id']}'),
          headers: _headers,
          body: jsonEncode({'used_count': nextUsed}),
        )
        .timeout(const Duration(seconds: 8));
  }

  Future<List<Map<String, dynamic>>> fetchActiveDrivers() async {
    if (!AppConfig.isBackendConfigured) return [];
    final uri = Uri.parse('$_rest/drivers?status=neq.${Uri.encodeQueryComponent('غير متصل')}');
    final res = await http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return [];
    return (jsonDecode(res.body) as List).cast<Map<String, dynamic>>();
  }

  Future<List<Map<String, dynamic>>> fetchAllDrivers() async {
    if (!AppConfig.isBackendConfigured) return [];
    final uri = Uri.parse('$_rest/drivers');
    final res = await http
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return [];
    return (jsonDecode(res.body) as List).cast<Map<String, dynamic>>();
  }
}
