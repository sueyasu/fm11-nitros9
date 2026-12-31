********************************************************************
* fm11serial - FM-11 Level 2 USART0 SCF driver
* Shared IRQ-driven receive/transmit and communication settings.
********************************************************************

                    nam       fm11serial
                    ttl       FM-11 Level 2 USART0 SCF driver

                    ifp1
                    use       defsfile
                    endc

edition             set       4
                    use       fm11serialbody.asm
