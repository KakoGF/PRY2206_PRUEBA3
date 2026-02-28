-- ========================================================================== --
--                                  Casos                                     --
-- ========================================================================== --
-- ==============================================================================
-- CASO 1: TRIGGER Y COMPROBACIÓN DE TABLAS
-- ==============================================================================

-- 1. CREACIÓN DEL TRIGGER
CREATE OR REPLACE TRIGGER TRG_ACTUALIZA_TOTAL_CONSUMOS
AFTER INSERT OR UPDATE OR DELETE ON CONSUMO
FOR EACH ROW
DECLARE
    v_monto_delta NUMBER;
    v_huesped_id  NUMBER;
BEGIN
    IF DELETING THEN
        v_huesped_id := :OLD.id_huesped;
        v_monto_delta := -(:OLD.monto); 
    ELSIF INSERTING THEN
        v_huesped_id := :NEW.id_huesped;
        v_monto_delta := :NEW.monto;    
    ELSIF UPDATING THEN
        v_huesped_id := :NEW.id_huesped;
        v_monto_delta := :NEW.monto - :OLD.monto; 
    END IF;

    UPDATE TOTAL_CONSUMOS
    SET monto_consumos = monto_consumos + v_monto_delta
    WHERE id_huesped = v_huesped_id;
    
    IF SQL%ROWCOUNT = 0 THEN
        INSERT INTO TOTAL_CONSUMOS (id_huesped, monto_consumos)
        VALUES (v_huesped_id, v_monto_delta);
    END IF;
END;
/

-- 2. MOSTRAR TABLAS "ANTES" DE LAS OPERACIONES
PROMPT === TABLA CONSUMO (ANTES) ===
SELECT id_consumo, id_reserva, id_huesped, monto 
FROM CONSUMO 
ORDER BY id_huesped, id_consumo;

PROMPT === TABLA TOTAL_CONSUMOS (ANTES) ===
SELECT id_huesped, monto_consumos 
FROM TOTAL_CONSUMOS 
ORDER BY id_huesped;

-- 3. EJECUTAR EL BLOQUE ANÓNIMO 
PROMPT === EJECUTANDO BLOQUE ANÓNIMO DE PRUEBAS ===
DECLARE    v_nuevo_id NUMBER;
BEGIN
    -- Obtenemos la ID siguiente a la última ingresada
    SELECT NVL(MAX(id_consumo), 0) + 1 INTO v_nuevo_id FROM CONSUMO;
    
    -- Operación 1: Inserta un nuevo consumo
    INSERT INTO CONSUMO (id_consumo, id_reserva, id_huesped, monto)
    VALUES (v_nuevo_id, 1587, 340006, 150);
    
    -- Operación 2: Elimina el consumo con ID 11473
    DELETE FROM CONSUMO WHERE id_consumo = 11473;
    
    -- Operación 3: Actualiza a US$ 95 el monto del consumo con ID 10688
    UPDATE CONSUMO SET monto = 95 WHERE id_consumo = 10688;
    
    COMMIT;
END;
/

-- 4. MOSTRAR TABLAS "DESPUÉS" DE LAS OPERACIONES
PROMPT === TABLA CONSUMO (DESPUÉS) ===
SELECT id_consumo, id_reserva, id_huesped, monto 
FROM CONSUMO 
ORDER BY id_huesped, id_consumo;

PROMPT === TABLA TOTAL_CONSUMOS (DESPUÉS) ===
SELECT id_huesped, monto_consumos 
FROM TOTAL_CONSUMOS 
ORDER BY id_huesped;

-- ==============================================================================
-- PASO 2: ESPECIFICACIÓN DEL PACKAGE 
-- ==============================================================================
CREATE OR REPLACE PACKAGE PKG_GESTION_COBRANZA IS
    -- Variable pública
    v_monto_tours_publico NUMBER;

    -- Función pública
    FUNCTION fn_monto_tours (p_id_huesped IN NUMBER) RETURN NUMBER;
    
    -- Procedimiento público para encapsular la inserción 
    PROCEDURE prc_guardar_detalle (
        p_id_huesped         IN NUMBER,
        p_nombre             IN VARCHAR2,
        p_agencia            IN VARCHAR2,
        p_alojamiento        IN NUMBER,
        p_consumos           IN NUMBER,
        p_tours              IN NUMBER,
        p_subtotal_pago      IN NUMBER,
        p_descuento_consumos IN NUMBER,
        p_descuentos_agencia IN NUMBER,
        p_total              IN NUMBER
    );
END PKG_GESTION_COBRANZA;
/

-- ==============================================================================
-- PASO 3: FUNCIONES INDEPENDIENTES 
-- ==============================================================================

-- 1. Función Agencia
CREATE OR REPLACE FUNCTION FN_OBTENER_AGENCIA (
    p_id_huesped IN NUMBER
) RETURN VARCHAR2 IS
    v_nombre_agencia VARCHAR2(50);
    v_error_msg      VARCHAR2(300);
    v_subprog        VARCHAR2(200);
BEGIN    
    SELECT A.nom_agencia 
    INTO v_nombre_agencia
    FROM HUESPED H
    JOIN AGENCIA A ON H.id_agencia = A.id_agencia
    WHERE H.id_huesped = p_id_huesped;
    
    RETURN v_nombre_agencia;
EXCEPTION
    WHEN OTHERS THEN
        -- Capturamos el error y armamos el mensaje
        v_subprog := 'Error en la función FN_OBTENER_AGENCIA al recuperar la agencia del cliente con ID ' || p_id_huesped;
        v_error_msg := SUBSTR(SQLERRM, 1, 300);
        
        INSERT INTO REG_ERRORES (id_error, nomsubprograma, msg_error)
        VALUES (sq_error.NEXTVAL, v_subprog, v_error_msg);
        
        RETURN 'NO REGISTRA AGENCIA'; 
END;
/

-- 2. Función Consumos
CREATE OR REPLACE FUNCTION FN_MONTO_CONSUMOS (
    p_id_huesped IN NUMBER
) RETURN NUMBER IS
    v_monto     NUMBER;
    v_error_msg VARCHAR2(300);
    v_subprog   VARCHAR2(200);
BEGIN
    -- Si no tiene consumos, esto tirará el error ORA-01403 
    SELECT monto_consumos 
    INTO v_monto 
    FROM TOTAL_CONSUMOS 
    WHERE id_huesped = p_id_huesped;
    
    RETURN v_monto;
EXCEPTION
    WHEN NO_DATA_FOUND THEN
        v_subprog := 'Error en la función FN CONSUMOS al recuperar los consumos del cliente con ID ' || p_id_huesped;
        v_error_msg := SUBSTR(SQLERRM, 1, 300);
        
        INSERT INTO REG_ERRORES (id_error, nomsubprograma, msg_error)
        VALUES (sq_error.NEXTVAL, v_subprog, v_error_msg);
        
        RETURN 0; 
    WHEN OTHERS THEN
        RETURN 0;
END;
/

-- ==============================================================================
-- PASO 4: CUERPO DEL PACKAGE 
-- ==============================================================================
CREATE OR REPLACE PACKAGE BODY PKG_GESTION_COBRANZA IS

    -- Función
    FUNCTION fn_monto_tours (p_id_huesped IN NUMBER) RETURN NUMBER IS
        v_total NUMBER;
    BEGIN
        SELECT NVL(SUM(T.valor_tour * HT.num_personas), 0) INTO v_total
        FROM HUESPED_TOUR HT JOIN TOUR T ON HT.id_tour = T.id_tour
        WHERE HT.id_huesped = p_id_huesped;
        RETURN v_total;
    EXCEPTION
        WHEN OTHERS THEN RETURN 0;
    END fn_monto_tours;

    -- Procedimiento de Inserción 
    PROCEDURE prc_guardar_detalle (
        p_id_huesped IN NUMBER, p_nombre IN VARCHAR2, p_agencia IN VARCHAR2,
        p_alojamiento IN NUMBER, p_consumos IN NUMBER, p_tours IN NUMBER,
        p_subtotal_pago IN NUMBER, p_descuento_consumos IN NUMBER, 
        p_descuentos_agencia IN NUMBER, p_total IN NUMBER
    ) IS
    BEGIN
        INSERT INTO DETALLE_DIARIO_HUESPEDES (
            id_huesped, nombre, agencia, alojamiento, consumos, tours, 
            subtotal_pago, descuento_consumos, descuentos_agencia, total
        ) VALUES (
            p_id_huesped, p_nombre, p_agencia, p_alojamiento, p_consumos, p_tours, 
            p_subtotal_pago, p_descuento_consumos, p_descuentos_agencia, p_total
        );
    END prc_guardar_detalle;

END PKG_GESTION_COBRANZA;
/
-- ==============================================================================
-- PASO 5: PROCEDIMIENTO PRINCIPAL
-- ==============================================================================
CREATE OR REPLACE PROCEDURE PRC_PROCESAR_COBRANZA (
    p_fecha_proceso IN DATE, p_valor_dolar IN NUMBER
) IS
    k_cargo_pers_clp   CONSTANT NUMBER := 35000;
    
    v_monto_hab_total  NUMBER; v_monto_tours_usd  NUMBER; v_monto_cons_usd   NUMBER;
    v_cargo_pers_usd   NUMBER; v_subtotal_usd     NUMBER; v_pct_desc_cons    NUMBER;
    v_descuento_cons   NUMBER; v_descuento_age    NUMBER; v_total_usd        NUMBER;
    
    v_final_hab_clp    NUMBER; v_final_cons_clp   NUMBER; v_final_tour_clp   NUMBER;
    v_final_sub_clp    NUMBER; v_final_desc_cons  NUMBER; v_final_desc_age   NUMBER;
    v_final_total_clp  NUMBER;
    
    v_nom_agencia      VARCHAR2(50); 
    v_nom_completo     VARCHAR2(100);
    v_error_msg        VARCHAR2(300); 
    
    -- CURSOR 
    CURSOR c_huespedes IS
        SELECT 
            H.id_huesped,
            H.nom_huesped || ' ' || H.appat_huesped || ' ' || H.apmat_huesped AS nombre_cliente,
            NVL(SUM((Hab.valor_habitacion + Hab.valor_minibar) * R.estadia), 0) AS monto_hab_total,
            NVL(SUM(CASE UPPER(Hab.tipo_habitacion) 
                        WHEN 'S' THEN 1 
                        WHEN 'D' THEN 2 
                        WHEN 'T' THEN 3 
                        WHEN 'C' THEN 4 
                        ELSE 1 END), 1) AS total_personas
        FROM RESERVA R
        JOIN HUESPED H ON R.id_huesped = H.id_huesped
        LEFT JOIN DETALLE_RESERVA DR ON R.id_reserva = DR.id_reserva
        LEFT JOIN HABITACION Hab ON DR.id_habitacion = Hab.id_habitacion
        WHERE (R.ingreso + R.estadia) = p_fecha_proceso
        GROUP BY 
            H.id_huesped, H.nom_huesped, H.appat_huesped, H.apmat_huesped;

BEGIN
    EXECUTE IMMEDIATE 'TRUNCATE TABLE DETALLE_DIARIO_HUESPEDES';
    EXECUTE IMMEDIATE 'TRUNCATE TABLE REG_ERRORES';

    FOR r IN c_huespedes LOOP
        BEGIN 
            v_nom_completo := UPPER(r.nombre_cliente);
            v_monto_hab_total := r.monto_hab_total;
            
            -- Llama a funciones
            v_monto_cons_usd := FN_MONTO_CONSUMOS(r.id_huesped);
            v_monto_tours_usd := PKG_GESTION_COBRANZA.fn_monto_tours(r.id_huesped);
            PKG_GESTION_COBRANZA.v_monto_tours_publico := v_monto_tours_usd;
            
            -- Cálculo de cargo por personas
            v_cargo_pers_usd := (k_cargo_pers_clp * r.total_personas) / p_valor_dolar;
            
            -- Subtotal estricto SIN sumar los tours
            v_subtotal_usd := v_monto_hab_total + v_monto_cons_usd + v_cargo_pers_usd;
            
            -- Descuento Consumos
            v_pct_desc_cons := 0;
            IF v_monto_cons_usd > 0 THEN
                BEGIN
                    SELECT pct INTO v_pct_desc_cons
                    FROM TRAMOS_CONSUMOS
                    WHERE v_monto_cons_usd BETWEEN vmin_tramo AND vmax_tramo;
                EXCEPTION
                    WHEN OTHERS THEN v_pct_desc_cons := 0;
                END;
            END IF;
            v_descuento_cons := v_monto_cons_usd * v_pct_desc_cons;
            
            -- Descuento Agencia
            v_nom_agencia := FN_OBTENER_AGENCIA(r.id_huesped);
            IF UPPER(v_nom_agencia) = 'VIAJES ALBERTI' THEN
                v_descuento_age := v_subtotal_usd * 0.12; 
            ELSE
                v_descuento_age := 0;
            END IF;
            
            -- Total a pagar final
            v_total_usd := v_subtotal_usd - v_descuento_age - v_descuento_cons;
            
            -- Conversión a Pesos sin decimales
            v_final_hab_clp   := ROUND(v_monto_hab_total * p_valor_dolar);
            v_final_cons_clp  := ROUND(v_monto_cons_usd * p_valor_dolar);
            v_final_tour_clp  := ROUND(v_monto_tours_usd * p_valor_dolar);
            v_final_sub_clp   := ROUND(v_subtotal_usd * p_valor_dolar);
            v_final_desc_cons := ROUND(v_descuento_cons * p_valor_dolar);
            v_final_desc_age  := ROUND(v_descuento_age * p_valor_dolar);
            v_final_total_clp := ROUND(v_total_usd * p_valor_dolar);

            -- Guardar
            PKG_GESTION_COBRANZA.prc_guardar_detalle(
                r.id_huesped, v_nom_completo, v_nom_agencia,
                v_final_hab_clp, v_final_cons_clp, v_final_tour_clp,
                v_final_sub_clp, v_final_desc_cons, v_final_desc_age,
                v_final_total_clp
            );
            
        EXCEPTION
            WHEN OTHERS THEN
                v_error_msg := 'Error crítico Huesped ' || r.id_huesped || ': ' || SUBSTR(SQLERRM, 1, 200);
                INSERT INTO REG_ERRORES (id_error, nomsubprograma, msg_error)
                VALUES (sq_error.NEXTVAL, 'PRC_PROCESAR_COBRANZA', v_error_msg);
        END; 
    END LOOP;
    COMMIT;
END;
/
-- ==============================================================================
-- PASO 6 : Ejecutar
-- ==============================================================================
SET SERVEROUTPUT ON;

BEGIN
    DBMS_OUTPUT.PUT_LINE('--- INICIANDO CIERRE DE COBRANZAS ---');
    PRC_PROCESAR_COBRANZA(TO_DATE('18/08/2021', 'DD/MM/YYYY'), 915);
    DBMS_OUTPUT.PUT_LINE('Proceso finalizado con éxito.');
END;
/

-- VER RESULTADOS:
SELECT * FROM DETALLE_DIARIO_HUESPEDES ORDER BY nombre;

-- REPORTE 2: La tabla de errores (Verificando la Agencia)
PROMPT == REGISTRO DE ERRORES ==
SELECT * FROM REG_ERRORES;