import 'package:flutter/material.dart';

import '../../models/arranger_style.dart';
import '../../services/arranger.dart';
import 'arranger_look.dart';

/// Shows the rhythms to choose from. The one touched is used at once, and the
/// list stays open to try others.
Future<void> showArrangerStyles(BuildContext context, Arranger arranger) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: ArrangerLook.panel,
      builder: (context) => FractionallySizedBox(
        heightFactor: 0.8,
        child: ListenableBuilder(
          listenable: arranger,
          builder: (context, _) => GridView.builder(
            padding: const EdgeInsets.all(10),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 200,
              mainAxisExtent: 60,
            ),
            itemCount: arranger.styles.length,
            itemBuilder: (_, index) => _tile(arranger, arranger.styles[index]),
          ),
        ),
      ),
    );

/// One rhythm.
Widget _tile(Arranger arranger, ArrangerStyle style) => ArrangerButton(
      label: style.name,
      isOn: arranger.style?.id == style.id,
      onPressed: () => arranger.choose(style),
    );
