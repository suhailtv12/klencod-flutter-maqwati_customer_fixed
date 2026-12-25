import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../models/cart_item.dart';
import '../models/driver.dart';
import '../models/order.dart';
import '../models/product.dart';
import '../models/user_profile.dart';
import '../services/api_service.dart';

/// حالة التطبيق الحقيقية مربوطة مباشرة بلوحة التحكم عبر Supabase مع حفظ الجلسة محلياً.
class AppState extends ChangeNotifier {
  final MaqwatiApiService _api = MaqwatiApiService();

  List<Product> _products = [];
  List<String> _categories = List.of(AppConfig.defaultCategories);
  List<String> _supportedCities = List.of(AppConfig.supportedCities);
  final Map<String, double> _cityDeliveryFees = {};
  final List<CartItem> _cart = [];
  final Set<String> _favoriteIds = {};
  final List<CustomerOrder> _orders = [];
  final List<WalletTransaction> _transactions = [];
  final List<SavedAddress> _addresses = [];
  final List<AppNotification> _notifications = [];
  final List<String> _guestOrderNumbers = [];

  UserProfile user = UserProfile(
    name: 'ضيف مقوتي',
    phone: '',
    isVerified: false,
    walletBalance: 0,
    loyaltyPoints: 0,
  );

  bool isAuthenticated = false;
  bool isBlocked = false;
  bool isLoadingProducts = false;
  int currentTab = 0; // 0: الرئيسية, 1: المفضلة, 2: الأصناف, 3: الطلبات, 4: حسابي
  String selectedCity = AppConfig.supportedCities.first;
  String selectedCategory = 'الكل';
  String sortOption = 'الأحدث';
  String searchQuery = '';
  double deliveryFee = 1000;
  double defaultDeliveryFee = 1000;
  String appName = 'مقوتي';
  String appTagline = 'توصيل سريع .. من عندنا إليكم ..';
  String logoUrl = '';
  String heroBannerUrl = '';
  String primaryColorHex = '#0B7A3E';
  String announcementText = '';
  String supportWhatsapp = '+967770000000';
  bool maintenanceMode = false;
  double promoDiscount = 0;
  String? appliedPromoCode;

  List<Product> get products => _products;
  List<String> get categories => _categories;
  List<String> get supportedCities => _supportedCities;
  List<CartItem> get cart => _cart;
  List<CustomerOrder> get orders => _orders;
  List<WalletTransaction> get transactions => _transactions;
  List<SavedAddress> get addresses => _addresses;
  List<AppNotification> get notifications => _notifications;

  int get unreadNotificationsCount =>
      _notifications.where((n) => !n.isRead).length;

  int get cartItemCount =>
      _cart.fold<int>(0, (sum, item) => sum + item.quantity);

  double get subtotal =>
      _cart.fold<double>(0, (sum, item) => sum + item.totalPrice);

  double get total =>
      (subtotal + (_cart.isEmpty ? 0 : deliveryFee) - promoDiscount)
          .clamp(0, double.infinity);

  List<Product> get filteredProducts {
    final list = _products.where((p) {
      final matchesCategory =
          selectedCategory == 'الكل' || p.category == selectedCategory;
      final q = searchQuery.trim();
      final matchesSearch = q.isEmpty ||
          p.name.contains(q) ||
          p.origin.contains(q) ||
          p.category.contains(q);
      return matchesCategory && matchesSearch;
    }).toList();

    if (sortOption == 'الأقل سعراً') {
      list.sort((a, b) => a.price.compareTo(b.price));
    } else if (sortOption == 'الأعلى سعراً') {
      list.sort((a, b) => b.price.compareTo(a.price));
    } else if (sortOption == 'الأعلى تقييماً') {
      list.sort((a, b) => b.rating.compareTo(a.rating));
    }
    return list;
  }

  List<Product> get favoriteProducts =>
      _products.where((p) => _favoriteIds.contains(p.id)).toList();

  bool isFavorite(String productId) => _favoriteIds.contains(productId);

  /// تهيئة الجلسة المحفوظة محلياً ثم المزامنة الكاملة مع Supabase
  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedPhone = prefs.getString('user_phone') ?? '';
      final savedName = prefs.getString('user_name') ?? 'عميل مقوتي';
      final savedAuth = prefs.getBool('is_authenticated') ?? false;
      final savedCity = prefs.getString('selected_city');
      final savedOrders = prefs.getStringList('guest_order_numbers') ?? [];
      final savedAddressesJson = prefs.getString('saved_addresses');

      if (savedCity != null && savedCity.isNotEmpty) {
        selectedCity = savedCity;
      }
      _guestOrderNumbers
        ..clear()
        ..addAll(savedOrders);

      if (savedAddressesJson != null && savedAddressesJson.isNotEmpty) {
        final List decoded = jsonDecode(savedAddressesJson) as List;
        _addresses
          ..clear()
          ..addAll(decoded.map((e) {
            final m = e as Map<String, dynamic>;
            return SavedAddress(
              id: m['id']?.toString() ?? '',
              label: m['label']?.toString() ?? 'المنزل',
              city: m['city']?.toString() ?? selectedCity,
              district: m['district']?.toString() ?? '',
              details: m['details']?.toString() ?? '',
              isDefault: m['isDefault'] == true,
            );
          }));
      }

      if (savedAuth && savedPhone.isNotEmpty) {
        isAuthenticated = true;
        user = UserProfile(
          name: savedName,
          phone: savedPhone,
          isVerified: true,
          walletBalance: user.walletBalance,
          loyaltyPoints: user.loyaltyPoints,
        );
      }
    } catch (_) {
      // ignore storage errors on first launch
    }
    await refreshProducts();
  }

  Future<void> _saveLocalSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('user_phone', user.phone);
      await prefs.setString('user_name', user.name);
      await prefs.setBool('is_authenticated', isAuthenticated);
      await prefs.setString('selected_city', selectedCity);
      await prefs.setStringList('guest_order_numbers', _guestOrderNumbers);
      await prefs.setString(
        'saved_addresses',
        jsonEncode(_addresses
            .map((a) => {
                  'id': a.id,
                  'label': a.label,
                  'city': a.city,
                  'district': a.district,
                  'details': a.details,
                  'isDefault': a.isDefault,
                })
            .toList()),
      );
    } catch (_) {}
  }

  Future<void> refreshProducts() async {
    isLoadingProducts = true;
    notifyListeners();
    try {
      final settings = await _api.fetchAppSettings();
      if (settings != null) {
        appName = settings['app_name']?.toString() ?? appName;
        appTagline = settings['tagline']?.toString() ?? appTagline;
        logoUrl = settings['logo_url']?.toString() ?? logoUrl;
        heroBannerUrl = settings['hero_banner_url']?.toString() ?? heroBannerUrl;
        primaryColorHex = settings['primary_color']?.toString() ?? primaryColorHex;
        announcementText = settings['announcement_text']?.toString() ?? announcementText;
        supportWhatsapp = settings['support_whatsapp']?.toString() ?? supportWhatsapp;
        defaultDeliveryFee =
            (settings['default_delivery_fee'] as num?)?.toDouble() ?? defaultDeliveryFee;
        deliveryFee = _cityDeliveryFees[selectedCity] ?? defaultDeliveryFee;
        maintenanceMode = settings['maintenance_mode'] == true;

        final waProv = settings['whatsapp_provider']?.toString() ?? '';
        if (waProv.isNotEmpty) AppConfig.whatsappProvider = waProv;
        final waUrl = settings['whatsapp_api_url']?.toString() ?? '';
        if (waUrl.isNotEmpty) AppConfig.whatsappApiUrl = waUrl;
        final waTok = settings['whatsapp_api_token']?.toString() ?? '';
        if (waTok.isNotEmpty) AppConfig.whatsappApiToken = waTok;
        final wsUrl = settings['tracking_ws_url']?.toString() ?? '';
        if (wsUrl.isNotEmpty) AppConfig.trackingWsUrl = wsUrl;
      }

      final regions = await _api.fetchRegions();
      if (regions.isNotEmpty) {
        _cityDeliveryFees.clear();
        final cities = <String>[];
        for (final r in regions) {
          final city = r['city']?.toString() ?? '';
          if (city.isNotEmpty) {
            cities.add(city);
            _cityDeliveryFees[city] =
                (r['delivery_fee'] as num?)?.toDouble() ?? defaultDeliveryFee;
          }
        }
        if (cities.isNotEmpty) {
          _supportedCities = cities;
          if (!_supportedCities.contains(selectedCity)) {
            selectedCity = _supportedCities.first;
          }
          deliveryFee = _cityDeliveryFees[selectedCity] ?? defaultDeliveryFee;
        }
      }

      final cats = await _api.fetchCategories();
      final live = await _api.fetchProducts();
      _products = live;
      final uniqueCats = {'الكل', ...cats, ...live.map((e) => e.category)};
      _categories = uniqueCats.toList();

      await Future.wait([
        refreshNotifications(),
        refreshCustomerProfile(),
        refreshOrders(),
      ]);
    } catch (_) {
      // keep current state when offline
    } finally {
      isLoadingProducts = false;
      notifyListeners();
    }
  }

  Future<void> refreshCustomerProfile() async {
    if (user.phone.trim().isEmpty) return;
    try {
      final row = await _api.fetchCustomerByPhone(user.phone);
      if (row != null) {
        user.walletBalance =
            (row['wallet_balance'] as num?)?.toDouble() ?? user.walletBalance;
        user.loyaltyPoints =
            (row['loyalty_points'] as num?)?.toInt() ?? user.loyaltyPoints;
        isBlocked = row['is_blocked'] == true;
      }
      final topups = await _api.fetchTopUpRequests(user.phone);
      if (topups.isNotEmpty) {
        _transactions
          ..clear()
          ..addAll(topups.map((t) {
            final status = t['status']?.toString() ?? 'معلق';
            final created = t['created_at']?.toString() ?? '';
            return WalletTransaction(
              id: t['id'].toString(),
              title: 'طلب شحن رصيد ($status)',
              subtitle: 'عبر ${t['method'] ?? ''}',
              amount: (t['amount'] as num?)?.toDouble() ?? 0,
              isCredit: status != 'مرفوض',
              date: DateTime.tryParse(created) ?? DateTime.now(),
            );
          }));
      }
    } catch (_) {}
  }

  Future<void> refreshNotifications() async {
    try {
      final rows = await _api.fetchNotifications(selectedCity);
      final readIds =
          _notifications.where((n) => n.isRead).map((n) => n.id).toSet();
      _notifications
        ..clear()
        ..addAll(rows.map((r) {
          final id = r['id'].toString();
          final created = (r['created_at']?.toString() ?? '');
          final timeLabel =
              created.length >= 16 ? created.substring(0, 16).replaceAll('T', ' ') : 'الآن';
          return AppNotification(
            id: id,
            title: r['title']?.toString() ?? '',
            body: r['body']?.toString() ?? '',
            timeAgo: timeLabel,
            isRead: readIds.contains(id),
          );
        }));
      notifyListeners();
    } catch (_) {}
  }

  OrderStatus _mapOrderStatus(String raw) {
    switch (raw.trim()) {
      case 'قيد التجهيز':
      case 'تم التجهيز':
        return OrderStatus.preparing;
      case 'في الطريق':
        return OrderStatus.onTheWay;
      case 'مكتمل':
      case 'تم التوصيل':
        return OrderStatus.delivered;
      default:
        return OrderStatus.ordered;
    }
  }

  Future<void> refreshOrders() async {
    try {
      final rows = await _api.fetchOrders(
        phone: user.phone,
        orderNumbers: _guestOrderNumbers,
      );
      if (rows.isEmpty) return;

      final drivers = await _api.fetchAllDrivers();
      final driverByName = <String, Map<String, dynamic>>{};
      for (final d in drivers) {
        final name = d['name']?.toString() ?? '';
        if (name.isNotEmpty) driverByName[name] = d;
      }

      _orders
        ..clear()
        ..addAll(rows.map((m) {
          final driverName = m['driver_name']?.toString() ?? 'لم يُعيّن بعد';
          final driverMap = driverByName[driverName];
          final itemsRaw = m['items_json'];
          final parsedItems = <CartItem>[];
          if (itemsRaw is List) {
            for (final item in itemsRaw) {
              if (item is Map) {
                parsedItems.add(CartItem(
                  product: Product(
                    id: item['product_id']?.toString() ?? '',
                    name: item['name']?.toString() ?? 'صنف',
                    category: item['category']?.toString() ?? '',
                    origin: item['origin']?.toString() ?? '',
                    price: (item['price'] as num?)?.toDouble() ?? 0,
                    description: '',
                    rating: 5.0,
                    reviewsCount: 0,
                    freshnessLabel: 'قطف اليوم',
                    accentShade: 0,
                  ),
                  quantity: (item['quantity'] as num?)?.toInt() ?? 1,
                  selectedBundle: item['bundle']?.toString() ?? 'علاقة عادية',
                ));
              }
            }
          }

          final statusStr = m['status']?.toString() ?? 'قيد الانتظار';
          final mappedStatus = _mapOrderStatus(statusStr);
          return CustomerOrder(
            id: m['id'].toString(),
            orderNumber: m['order_number']?.toString() ?? '',
            items: parsedItems,
            subtotal: (m['subtotal'] as num?)?.toDouble() ?? 0,
            deliveryFee: (m['delivery_fee'] as num?)?.toDouble() ?? 0,
            discount: (m['discount'] as num?)?.toDouble() ?? 0,
            total: (m['total'] as num?)?.toDouble() ?? 0,
            status: mappedStatus,
            createdAt: DateTime.tryParse(m['created_at']?.toString() ?? '') ??
                DateTime.now(),
            address: '${m['city'] ?? ''} - ${m['address_details'] ?? ''}',
            paymentMethod: m['payment_method']?.toString() ?? 'عند الاستلام',
            etaMinutes: mappedStatus == OrderStatus.onTheWay ? 15 : 30,
            driver: driverMap != null
                ? Driver(
                    id: driverMap['id'].toString(),
                    name: driverName,
                    phone: driverMap['phone']?.toString() ?? '',
                    rating: (driverMap['rating'] as num?)?.toDouble() ?? 5.0,
                    tripsCount:
                        (driverMap['completed_orders'] as num?)?.toInt() ?? 0,
                    vehicle: driverMap['vehicle']?.toString() ?? 'دراجة نارية',
                  )
                : Driver(
                    id: 'pending',
                    name: driverName == 'لم يُعيّن بعد' || driverName == 'غير معين'
                        ? 'جاري تعيين مندوب...'
                        : driverName,
                    phone: '',
                    rating: 5.0,
                    tripsCount: 0,
                    vehicle: 'سيتم التحديث مباشرةً عند التعيين',
                  ),
          );
        }));
      notifyListeners();
    } catch (_) {}
  }

  Future<void> completeWhatsAppLogin({
    required String phone,
    String name = 'عميل مقوتي',
  }) async {
    user = UserProfile(
      name: name,
      phone: phone,
      isVerified: true,
      walletBalance: user.walletBalance,
      loyaltyPoints: user.loyaltyPoints,
    );
    isAuthenticated = true;
    currentTab = 0;
    notifyListeners();
    await _saveLocalSession();
    await _api.upsertCustomer(phone: phone, name: name, city: selectedCity);
    await refreshProducts();
  }

  Future<void> logout() async {
    isAuthenticated = false;
    isBlocked = false;
    user = UserProfile(
      name: 'ضيف مقوتي',
      phone: '',
      isVerified: false,
      walletBalance: 0,
      loyaltyPoints: 0,
    );
    notifyListeners();
    await _saveLocalSession();
  }

  void setTab(int index) {
    currentTab = index;
    notifyListeners();
    if (index == 3) {
      refreshOrders();
    }
  }

  void setCity(String city) {
    selectedCity = city;
    deliveryFee = _cityDeliveryFees[city] ?? defaultDeliveryFee;
    notifyListeners();
    _saveLocalSession();
    refreshNotifications();
  }

  void setCategory(String category) {
    selectedCategory = category;
    notifyListeners();
  }

  void setSortOption(String option) {
    sortOption = option;
    notifyListeners();
  }

  void setSearchQuery(String query) {
    searchQuery = query;
    notifyListeners();
  }

  void toggleFavorite(String productId) {
    if (_favoriteIds.contains(productId)) {
      _favoriteIds.remove(productId);
    } else {
      _favoriteIds.add(productId);
    }
    notifyListeners();
  }

  void addToCart(Product product, {String bundle = 'علاقة عادية', int qty = 1}) {
    final existingIdx = _cart.indexWhere(
      (item) => item.product.id == product.id && item.selectedBundle == bundle,
    );
    if (existingIdx >= 0) {
      _cart[existingIdx].quantity += qty;
    } else {
      _cart.add(CartItem(
        product: product,
        quantity: qty,
        selectedBundle: bundle,
      ));
    }
    notifyListeners();
  }

  void updateQuantity(int index, int delta) {
    if (index < 0 || index >= _cart.length) return;
    _cart[index].quantity += delta;
    if (_cart[index].quantity <= 0) {
      _cart.removeAt(index);
    }
    notifyListeners();
  }

  void removeFromCart(int index) {
    if (index < 0 || index >= _cart.length) return;
    _cart.removeAt(index);
    notifyListeners();
  }

  Future<bool> applyPromoCode(String code) async {
    final normalized = code.trim().toUpperCase();
    if (normalized.isEmpty) return false;
    final res = await _api.validateCoupon(normalized, subtotal);
    if (res != null && res['valid'] == true) {
      appliedPromoCode = normalized;
      promoDiscount =
          (res['discount_amount'] as num? ?? res['discount'] as num?)
                  ?.toDouble() ??
              0;
      notifyListeners();
      return true;
    }
    return false;
  }

  Future<bool> topUpWallet(double amount, String method) async {
    final ok = await _api.submitTopUpRequest(
      customerName: user.name,
      customerPhone: user.phone,
      method: method,
      amount: amount,
    );
    if (ok) {
      _transactions.insert(
        0,
        WalletTransaction(
          id: 't_${DateTime.now().millisecondsSinceEpoch}',
          title: 'طلب شحن رصيد (معلق)',
          subtitle: 'عبر $method — بانتظار تأكيد الإدارة',
          amount: amount,
          isCredit: true,
          date: DateTime.now(),
        ),
      );
      notifyListeners();
    }
    return ok;
  }

  bool redeemPoints(int pointsToRedeem) {
    if (user.loyaltyPoints < pointsToRedeem || pointsToRedeem <= 0) {
      return false;
    }
    final cashValue = pointsToRedeem * 10.0;
    user.loyaltyPoints -= pointsToRedeem;
    user.walletBalance += cashValue;
    _transactions.insert(
      0,
      WalletTransaction(
        id: 't_${DateTime.now().millisecondsSinceEpoch}',
        title: 'استبدال نقاط الولاء',
        subtitle: 'استبدال $pointsToRedeem نقطة',
        amount: cashValue,
        isCredit: true,
        date: DateTime.now(),
      ),
    );
    notifyListeners();
    if (user.phone.isNotEmpty) {
      _api.updateCustomerStats(
        phone: user.phone,
        walletBalance: user.walletBalance,
        loyaltyPoints: user.loyaltyPoints,
      );
    }
    return true;
  }

  Future<CustomerOrder> placeOrder({
    required String address,
    required String paymentMethod,
  }) async {
    final orderNum =
        '#MQ${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';
    final orderSubtotal = subtotal;
    final orderTotal = total;
    final usedCoupon = appliedPromoCode;

    final itemsSummary = _cart
        .map((e) => '${e.product.name} (${e.selectedBundle}) × ${e.quantity}')
        .join('، ');
    final itemsJson = _cart
        .map((e) => {
              'product_id': e.product.id,
              'name': e.product.name,
              'category': e.product.category,
              'origin': e.product.origin,
              'bundle': e.selectedBundle,
              'quantity': e.quantity,
              'price': e.product.price,
            })
        .toList();

    final created = await _api.submitOrder({
      'order_number': orderNum,
      'customer_name': user.name,
      'customer_phone': user.phone,
      'city': selectedCity,
      'address_details': address,
      'items_summary': itemsSummary,
      'items_json': itemsJson,
      'subtotal': orderSubtotal,
      'discount': promoDiscount,
      'delivery_fee': deliveryFee,
      'total': orderTotal,
      'coupon_code': usedCoupon,
      'payment_method': paymentMethod,
    });

    if (usedCoupon != null && usedCoupon.isNotEmpty) {
      await _api.incrementCouponUsage(usedCoupon);
    }

    if (paymentMethod == 'محفظة مقوتي' && user.walletBalance >= orderTotal) {
      user.walletBalance -= orderTotal;
      _transactions.insert(
        0,
        WalletTransaction(
          id: 't_${DateTime.now().millisecondsSinceEpoch}',
          title: 'دفع طلب $orderNum',
          subtitle: '${_cart.length} أصناف',
          amount: orderTotal,
          isCredit: false,
          date: DateTime.now(),
        ),
      );
      if (user.phone.isNotEmpty) {
        await _api.updateCustomerStats(
          phone: user.phone,
          walletBalance: user.walletBalance,
          loyaltyPoints: user.loyaltyPoints + (orderTotal ~/ 500),
          ordersCount: _orders.length + 1,
        );
      }
    } else if (user.phone.isNotEmpty) {
      await _api.updateCustomerStats(
        phone: user.phone,
        loyaltyPoints: user.loyaltyPoints + (orderTotal ~/ 500),
        ordersCount: _orders.length + 1,
      );
    }

    _guestOrderNumbers.insert(0, orderNum);
    await _saveLocalSession();

    final newOrder = CustomerOrder(
      id: created?['id']?.toString() ??
          'ord_${DateTime.now().millisecondsSinceEpoch}',
      orderNumber: orderNum,
      items: _cart
          .map((e) => CartItem(
                product: e.product,
                quantity: e.quantity,
                selectedBundle: e.selectedBundle,
              ))
          .toList(),
      subtotal: orderSubtotal,
      deliveryFee: deliveryFee,
      discount: promoDiscount,
      total: orderTotal,
      status: OrderStatus.ordered,
      createdAt: DateTime.now(),
      address: address,
      paymentMethod: paymentMethod,
      etaMinutes: 25,
      driver: const Driver(
        id: 'pending',
        name: 'جاري تعيين مندوب...',
        phone: '',
        rating: 0,
        tripsCount: 0,
        vehicle: 'سيتم التحديث مباشرةً عند التعيين',
      ),
    );

    _orders.insert(0, newOrder);
    _cart.clear();
    promoDiscount = 0;
    appliedPromoCode = null;
    notifyListeners();
    return newOrder;
  }

  void addAddress(SavedAddress addr) {
    if (addr.isDefault) {
      for (final a in _addresses) {
        a.isDefault = false;
      }
    }
    _addresses.add(addr);
    notifyListeners();
    _saveLocalSession();
  }

  void markAllNotificationsRead() {
    for (final n in _notifications) {
      n.isRead = true;
    }
    notifyListeners();
  }
}
