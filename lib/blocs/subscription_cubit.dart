import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import '../services/subscription_service.dart';

// ── States ──────────────────────────────────────────────────────────────

abstract class SubscriptionState extends Equatable {
  const SubscriptionState();
  @override
  List<Object?> get props => [];
}

class SubscriptionInitial extends SubscriptionState {
  const SubscriptionInitial();
}

class SubscriptionLoading extends SubscriptionState {
  const SubscriptionLoading();
}

/// Free tier — ads shown, single profile only.
class SubscriptionFree extends SubscriptionState {
  final ProductDetails? product; // null if store unavailable
  const SubscriptionFree({this.product});
  @override
  List<Object?> get props => [product];
}

class SubscriptionPurchasing extends SubscriptionState {
  const SubscriptionPurchasing();
}

/// Pro tier — no ads, unlimited profiles.
class SubscriptionPro extends SubscriptionState {
  const SubscriptionPro();
}

class SubscriptionError extends SubscriptionState {
  final String message;
  final ProductDetails? product;
  const SubscriptionError(this.message, {this.product});
  @override
  List<Object?> get props => [message, product];
}

// ── Cubit ───────────────────────────────────────────────────────────────

class SubscriptionCubit extends Cubit<SubscriptionState> {
  final SubscriptionService _service;
  StreamSubscription<bool>? _sub;

  SubscriptionCubit(this._service) : super(const SubscriptionInitial());

  /// Call after SubscriptionService.init() completes.
  Future<void> load() async {
    _sub?.cancel();
    _sub = _service.statusStream.listen((isPro) {
      if (isPro) {
        emit(const SubscriptionPro());
      }
    });

    if (_service.isPro) {
      emit(const SubscriptionPro());
    } else {
      emit(SubscriptionFree(product: _service.proProduct));
    }
  }

  /// Reload products from store.
  Future<void> reload() async {
    emit(const SubscriptionLoading());
    try {
      await _service.reload();
      if (_service.isPro) {
        emit(const SubscriptionPro());
      } else {
        emit(SubscriptionFree(product: _service.proProduct));
      }
    } catch (e) {
      emit(SubscriptionError(e.toString(), product: _service.proProduct));
    }
  }

  /// Kick off the purchase flow.
  Future<void> purchase() async {
    final currentProduct = _service.proProduct;
    try {
      emit(const SubscriptionPurchasing());
      final ok = await _service.buy();
      if (!ok && !_service.isPro) {
        emit(SubscriptionFree(product: currentProduct));
      }
    } catch (e) {
      emit(SubscriptionError(e.toString(), product: currentProduct));
    }
  }

  /// Restore previous purchases.
  Future<void> restore() async {
    final currentProduct = _service.proProduct;
    try {
      emit(const SubscriptionPurchasing());
      await _service.restore();
      // Brief wait for purchaseStream events before checking restored status
      await Future.delayed(const Duration(milliseconds: 1500));
      if (!_service.isPro) {
        emit(SubscriptionFree(product: currentProduct));
      }
    } catch (e) {
      emit(SubscriptionError(e.toString(), product: currentProduct));
    }
  }

  bool get isPro => state is SubscriptionPro;

  @override
  Future<void> close() {
    _sub?.cancel();
    _service.dispose();
    return super.close();
  }
}
