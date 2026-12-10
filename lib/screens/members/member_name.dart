import 'package:flutter/material.dart';

/// Member names occupy the physical right of an Arabic list or heading,
/// independently from the locale of the route that opens it.
class MemberName extends StatelessWidget {
  const MemberName(this.name, {super.key, this.style, this.maxLines = 1});

  final String name;
  final TextStyle? style;
  final int maxLines;

  @override
  Widget build(BuildContext context) => Text(
        name,
        textDirection: TextDirection.rtl,
        textAlign: TextAlign.right,
        style: style,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
      );
}

/// Directionality moves the trailing data left; right-aligning text alone
/// cannot move a ListTile's leading/trailing slots in an LTR host.
class MemberNameTile extends StatelessWidget {
  const MemberNameTile({
    super.key,
    required this.name,
    this.subtitle,
    this.trailing,
  });

  final String name;
  final Widget? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.rtl,
        child: ListTile(
          title: MemberName(name, maxLines: 2),
          subtitle: subtitle,
          trailing: trailing,
        ),
      );
}
