class FridgeItem {
    const FridgeItem({
        required this.key,
        required this.name,
        this.fullness = ' Full',
        this.expiration = '',
        this.type = '',
        this.barcode = '',
    });

    final String key;
    final String name;
    final String expiration;
    final String type;
    final String barcode;

    // builds a [FridgeItem] from the firebase entry
    // [key] is the database key, [data] is the value

    factory FridgeItem.fromMap(String key, Map data) {
        return FridgeItem(
            key: key,
            name: (data['name'] as String?) ?? '',
            fullness: (data['fullness'] as String?) ?? ' Full',
            expiration: (data['type'] as String?) ?? '',
            type: (data['type'] as String?) ?? '',
            barcode: (data['barcode'] as String?) ?? '',
        );
    }

    Map<String, dynamic> toMap() {
        return {
            'name': name,
            'fullness': fullness,
            'expiration': expiration,
            'type': type,
            'barcode': barcode,
        };
    }

    FridgeItem copyWith({
        String? name,
        String? fullness,
        String? expiration,
        String? type,
        String? barcode,
    }) {
        return FridgeItem(
            key: key,
            name: name ?? this.name,
            fullness: fullness ?? this.fullness,
            expiration: expiration ?? this.expiration,
            type: type ?? this.type,
            barcode: barcode ?? this.barcode,
        );
    }

    @override
    bool operator ==(Object other) =>
        other is FridgeItem &&
        other.key == key &&
        other.name == name &&
        other.fullness == fullness &&
        other.expiration == expiration &&
        other.type == type &&
        other.barcode == barcode;
    
    @override
    int get hashCode =>
        Object.hash(key, name, fullness, expiration, type, barcode);

    @override
    String toString() =>
        'FridgeItem(key: $key, name: $name, fullness: $fullness, expiration: $expiration)';
}