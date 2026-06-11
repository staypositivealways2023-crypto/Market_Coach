import 'package:flutter/material.dart';

class TimeframeSelector extends StatelessWidget {
  final String selectedTimeframe;
  final ValueChanged<String> onChanged;
  final bool isCrypto;
  final List<String>? supportedTimeframes;

  const TimeframeSelector({
    super.key,
    required this.selectedTimeframe,
    required this.onChanged,
    this.isCrypto = false,
    this.supportedTimeframes,
  });

  static const _timeframes = [
    '1m',
    '5m',
    '15m',
    '30m',
    '1h',
    '2h',
    '4h',
    '12h',
    '1D',
    '1W',
    '4W',
    '1M',
    '3M',
    '6M',
    '1Y',
    '5Y',
  ];

  @override
  Widget build(BuildContext context) {
    final timeframes = supportedTimeframes ?? _timeframes;

    // Ensure selected value exists in list; fall back to first item.
    final effectiveSelected =
        timeframes.contains(selectedTimeframe) ? selectedTimeframe : timeframes.first;

    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF111925),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white12),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: effectiveSelected,
          isDense: true,
          icon: const Icon(
            Icons.keyboard_arrow_down_rounded,
            color: Color(0xFF8A95A3),
            size: 16,
          ),
          dropdownColor: const Color(0xFF111925),
          style: const TextStyle(
            color: Color(0xFFE2E8F0),
            fontSize: 12,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.2,
          ),
          // Selected item shown in the button — highlighted in accent colour.
          selectedItemBuilder: (context) => timeframes
              .map(
                (tf) => Center(
                  child: Text(
                    tf,
                    style: const TextStyle(
                      color: Color(0xFF12A28C),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.3,
                    ),
                  ),
                ),
              )
              .toList(),
          items: timeframes
              .map(
                (tf) => DropdownMenuItem<String>(
                  value: tf,
                  child: Text(
                    tf,
                    style: TextStyle(
                      color: tf == effectiveSelected
                          ? const Color(0xFF12A28C)
                          : const Color(0xFFE2E8F0),
                      fontSize: 12,
                      fontWeight: tf == effectiveSelected
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                ),
              )
              .toList(),
          onChanged: (tf) {
            if (tf != null && tf != selectedTimeframe) onChanged(tf);
          },
        ),
      ),
    );
  }
}
