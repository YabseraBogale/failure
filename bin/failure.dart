import 'dart:convert';
import 'dart:io';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as io;
import 'package:shelf_router/shelf_router.dart';
void main(List<String> arguments) async{
  final router=Router()
                ..get("/",(Request req){
                  return Response.ok("Hello World");
                } )
  ;
  final handler=const Pipeline()
                .addMiddleware(logRequests())
                .addHandler(router.call);
  final port=int.parse(Platform.environment['port']?? '8080');
  final server=await io.serve(handler, InternetAddress.anyIPv4, port);
  print("Listening on http://${server.address.host}:${server.port}");
}
