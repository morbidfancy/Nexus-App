import 'package:material_ui/material_ui.dart';

class CatalogScreen extends StatelessWidget {
  const CatalogScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Catalog')),
      body: const Center(
        child: Text('Add services from the integration catalog.'),
      ),
    );
  }
}
