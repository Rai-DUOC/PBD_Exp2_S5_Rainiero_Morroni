/* ============================================================================
   Sumativa 2 - Programación Base de Datos
   CASO: ALL THE BEST
   ============================================================================ */

-- Variable Bind
VARIABLE b_anno_proceso NUMBER;
-- Mismo año de ejecuccion
EXEC :b_anno_proceso := EXTRACT(YEAR FROM SYSDATE);

DECLARE
    -- VARRAY para tipo de transacciones
    TYPE t_arr_codigos IS VARRAY(2) OF NUMBER;
    v_codigos_procesar t_arr_codigos := t_arr_codigos(102, 103);

    -- Bloque PL/SQL
    TYPE t_datos_transaccion IS RECORD (
        numrun          CLIENTE.NUMRUN%TYPE,
        dvrun           CLIENTE.DVRUN%TYPE,
        nro_tarjeta     TARJETA_CLIENTE.NRO_TARJETA%TYPE,
        nro_transaccion TRANSACCION_TARJETA_CLIENTE.NRO_TRANSACCION%TYPE,
        fecha_trans     DATE,
        monto_total     TRANSACCION_TARJETA_CLIENTE.MONTO_TOTAL_TRANSACCION%TYPE,
        nombre_tipo     TIPO_TRANSACCION_TARJETA.NOMBRE_TPTRAN_TARJETA%TYPE
    );
    r_transaccion t_datos_transaccion;

    -- Variables
    v_anno_exec         NUMBER;
    v_porc_aporte       TRAMO_APORTE_SBIF.PORC_APORTE_SBIF%TYPE;
    v_monto_aporte      NUMBER(10);
    v_total_proc        NUMBER := 0;
    v_total_esperado    NUMBER;
    
    -- Variables acumuladoras
    v_acum_monto_mes    NUMBER(12) := 0;
    v_acum_aporte_mes   NUMBER(12) := 0;

    -- Excepciones
    e_monto_invalido    EXCEPTION;
    e_valor_muy_grande  EXCEPTION; -- Var para excepcion No Predefinida para un numero demasiado grande
    -- -> Excepcion No Predefinida (ORA-01438)
    PRAGMA EXCEPTION_INIT(e_valor_muy_grande, -01438);

    -- CURSOR 1 (Resumen)
    CURSOR c_resumen_mensual IS
        SELECT TO_CHAR(tt.fecha_transaccion, 'MMYYYY') as mes_anno,
               tp.cod_tptran_tarjeta,
               tp.nombre_tptran_tarjeta
          FROM TRANSACCION_TARJETA_CLIENTE tt
          JOIN TIPO_TRANSACCION_TARJETA tp ON tt.cod_tptran_tarjeta = tp.cod_tptran_tarjeta
         WHERE EXTRACT(YEAR FROM tt.fecha_transaccion) = v_anno_exec
           AND tt.cod_tptran_tarjeta IN (v_codigos_procesar(1), v_codigos_procesar(2))
         GROUP BY TO_CHAR(tt.fecha_transaccion, 'MMYYYY'), tp.cod_tptran_tarjeta, tp.nombre_tptran_tarjeta
         ORDER BY mes_anno ASC, tp.nombre_tptran_tarjeta ASC;

    -- CURSOR 2 (Detalle con parametro)
    CURSOR c_detalle_transac (p_mes_anno VARCHAR2, p_cod_tipo NUMBER) IS
        SELECT c.numrun, c.dvrun, tc.nro_tarjeta, tt.nro_transaccion,
               tt.fecha_transaccion, tt.monto_total_transaccion, tp.nombre_tptran_tarjeta
          FROM CLIENTE c
          JOIN TARJETA_CLIENTE tc ON c.numrun = tc.numrun
          JOIN TRANSACCION_TARJETA_CLIENTE tt ON tc.nro_tarjeta = tt.nro_tarjeta
          JOIN TIPO_TRANSACCION_TARJETA tp ON tt.cod_tptran_tarjeta = tp.cod_tptran_tarjeta
         WHERE TO_CHAR(tt.fecha_transaccion, 'MMYYYY') = p_mes_anno
           AND tt.cod_tptran_tarjeta = p_cod_tipo
         ORDER BY tt.fecha_transaccion ASC, c.numrun ASC;

BEGIN
    v_anno_exec := :b_anno_proceso;

    -- Truncado inicial
    EXECUTE IMMEDIATE 'TRUNCATE TABLE DETALLE_APORTE_SBIF';
    EXECUTE IMMEDIATE 'TRUNCATE TABLE RESUMEN_APORTE_SBIF';

    -- Obtener total para validar
    SELECT COUNT(*) INTO v_total_esperado
      FROM TRANSACCION_TARJETA_CLIENTE
     WHERE EXTRACT(YEAR FROM fecha_transaccion) = v_anno_exec
       AND cod_tptran_tarjeta IN (102, 103);
       -- Codigo 101 corresponde a compras en tiendas Retail o asociadas. No se considera.

    -- Ciclo Resumen
    FOR r_res IN c_resumen_mensual LOOP
        
        v_acum_monto_mes := 0;
        v_acum_aporte_mes := 0;

        -- Ciclo Detalle
        OPEN c_detalle_transac(r_res.mes_anno, r_res.cod_tptran_tarjeta);
        LOOP
            FETCH c_detalle_transac INTO r_transaccion;
            EXIT WHEN c_detalle_transac%NOTFOUND;

            BEGIN
                -- -> Excepcion definida por usuario (Regla de negocio)
                -- Validar que el monto no sea igual o menor a $0
                IF r_transaccion.monto_total <= 0 THEN
                    RAISE e_monto_invalido;
                END IF;

                 SELECT porc_aporte_sbif INTO v_porc_aporte
                  FROM TRAMO_APORTE_SBIF
                 WHERE r_transaccion.monto_total BETWEEN tramo_inf_av_sav AND tramo_sup_av_sav;

                -- Calculo del monto
                v_monto_aporte := ROUND(r_transaccion.monto_total * v_porc_aporte / 100);

                -- Insercion Detalle
                INSERT INTO DETALLE_APORTE_SBIF
                (numrun, dvrun, nro_tarjeta, nro_transaccion, fecha_transaccion, tipo_transaccion, monto_transaccion, aporte_sbif)
                VALUES
                (r_transaccion.numrun, r_transaccion.dvrun, r_transaccion.nro_tarjeta, r_transaccion.nro_transaccion,
                 r_transaccion.fecha_trans, r_transaccion.nombre_tipo, r_transaccion.monto_total, v_monto_aporte);

                -- Acumular montos
                v_acum_monto_mes  := v_acum_monto_mes + r_transaccion.monto_total;
                v_acum_aporte_mes := v_acum_aporte_mes + v_monto_aporte;
                
                v_total_proc := v_total_proc + 1;
            
            -- Manejo de excepciones
            EXCEPTION
                -- -> Excepción Predefinida (NO_DATA_FOUND)
                WHEN NO_DATA_FOUND THEN
                    DBMS_OUTPUT.PUT_LINE('Error: No se encontro monto: ' || r_transaccion.monto_total);
                    v_monto_aporte := 0;
                WHEN e_monto_invalido THEN
                    DBMS_OUTPUT.PUT_LINE('Error: Monto de tarjeta invalido ' || r_transaccion.nro_tarjeta);
                WHEN e_valor_muy_grande THEN
                    DBMS_OUTPUT.PUT_LINE('Error: Valor muy alto.');
            END;

        END LOOP;
        CLOSE c_detalle_transac;

        -- Insercion Resumen
        INSERT INTO RESUMEN_APORTE_SBIF
        (mes_anno, tipo_transaccion, monto_total_transacciones, aporte_total_abif)
        VALUES
        (r_res.mes_anno, r_res.nombre_tptran_tarjeta, v_acum_monto_mes, v_acum_aporte_mes);

    END LOOP;

    -- Confirmacion / Rollback
    IF v_total_proc = v_total_esperado THEN
        COMMIT;
        DBMS_OUTPUT.PUT_LINE('Proceso Finalizado Exitosamente.');
        DBMS_OUTPUT.PUT_LINE('Total procesados: ' || v_total_proc);
    ELSE
        ROLLBACK;
        DBMS_OUTPUT.PUT_LINE('Error: Se esperaban ' || v_total_esperado || ' pero se procesaron ' || v_total_proc);
    END IF;

END;
/

/* =============================================================================
   CONSULTAS PARA VISUALIZAR TABLAS
   ============================================================================= */
-- === TABLA DETALLE_APORTE_SBIF ===
SELECT * FROM DETALLE_APORTE_SBIF;

-- === TABLA RESUMEN_APORTE_SBIF ===
SELECT * FROM RESUMEN_APORTE_SBIF ORDER BY MES_ANNO, TIPO_TRANSACCION;

-- FIN SCRIPT