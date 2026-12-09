import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/program.dart' show fmtNum;

/// 숫자 입력칸 (소수 허용 여부 선택)
class NumField extends StatelessWidget {
  const NumField({
    super.key,
    required this.controller,
    required this.label,
    this.suffix,
    this.decimal = true,
    this.hint,
    this.onChanged,
    this.enabled = true,
  });

  final TextEditingController controller;
  final String label;
  final String? suffix;
  final bool decimal;
  final String? hint;
  final ValueChanged<String>? onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      enabled: enabled,
      keyboardType: TextInputType.numberWithOptions(decimal: decimal),
      inputFormatters: [
        FilteringTextInputFormatter.allow(
            decimal ? RegExp(r'[0-9.,]') : RegExp(r'[0-9]')),
      ],
      onChanged: onChanged,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        suffixText: suffix,
        isDense: true,
      ),
    );
  }
}

double? parseDouble(String s) {
  final t = s.trim().replaceAll(',', '.');
  return t.isEmpty ? null : double.tryParse(t);
}

int? parseInt(String s) {
  final t = s.trim();
  return t.isEmpty ? null : int.tryParse(t);
}

String numText(num? v) => v == null ? '' : fmtNum(v.toDouble());
