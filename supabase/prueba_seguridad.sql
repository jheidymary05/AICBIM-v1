-- Prueba del candado. Todo ocurre dentro de una transacción que se deshace al final:
-- no deja ningún dato. Debe terminar con un ERROR que dice
-- "Solo el personal de AIC BIM puede modificar el estado..."; ese error es la señal de que funciona.
-- Reemplaza el UUID por el de una cuenta de cliente real (Authentication > Users).

begin;
  insert into public.projects (project_code, title, discipline, status, progress, user_id)
  values ('SEG-TEST-1', 'Prueba de seguridad', 'Arquitectura', 'En progreso', 0.10,
          'bf745679-9ead-40b6-b104-08757d0502c9');

  set local role authenticated;
  select set_config('request.jwt.claim.sub', 'bf745679-9ead-40b6-b104-08757d0502c9', true);

  -- 1) Esto SÍ debe funcionar: el cliente escribe una consulta
  update public.projects set client_feedback = 'consulta de prueba' where project_code = 'SEG-TEST-1';

  -- 2) Esto debe FALLAR con el mensaje del candado: el cliente intenta marcar su proyecto como completado
  update public.projects set status = 'Completado' where project_code = 'SEG-TEST-1';
rollback;
